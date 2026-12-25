-- CM138 draft: selected-day scanner inputs. No historical records rewritten.
BEGIN;
ALTER TABLE public.plato_id_scanner_uploads
 ADD COLUMN activity_date date,
 ADD COLUMN source_mode text NOT NULL DEFAULT 'plato_group'
 CHECK (source_mode IN ('plato_group','telegram_list'));
ALTER TABLE rewards.scanner_activity_receipts
 ADD COLUMN explicit_activity_date boolean NOT NULL DEFAULT false;
GRANT SELECT(singleton,instant_day,started_at) ON rewards.independent_source_activation TO rewards_scanner_intake;
CREATE POLICY scanner_intake_activation_day_read ON rewards.independent_source_activation FOR SELECT TO rewards_scanner_intake USING (singleton);
GRANT SELECT(activity_date) ON public.plato_id_scanner_uploads TO rewards_scanner_intake;
GRANT INSERT(explicit_activity_date) ON rewards.scanner_activity_receipts TO rewards_scanner_intake;
GRANT SELECT(explicit_activity_date) ON rewards.scanner_activity_receipts TO rewards_scanner_intake,rewards_report_worker;
-- Preserve old upload clients with nullable date; new UI supplies both.
CREATE FUNCTION private.scanner_validate_activity_metadata() RETURNS trigger
 LANGUAGE plpgsql SET search_path TO pg_catalog AS $$
BEGIN
 IF TG_OP='UPDATE' THEN
   IF NEW.activity_date IS DISTINCT FROM OLD.activity_date OR NEW.source_mode IS DISTINCT FROM OLD.source_mode THEN
      RAISE EXCEPTION 'Scanner activity date and source are immutable';
   END IF;
 ELSE
   IF NEW.activity_date IS NOT NULL AND NEW.activity_date>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date THEN
      RAISE EXCEPTION 'Scanner activity date cannot be in the future';
   END IF;
   IF NEW.source_mode='telegram_list' AND NEW.activity_date IS NULL THEN
      RAISE EXCEPTION 'Telegram scanner requires an activity date';
   END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.scanner_validate_activity_metadata() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER scanner_validate_activity_metadata BEFORE INSERT OR UPDATE OF activity_date,source_mode
 ON public.plato_id_scanner_uploads FOR EACH ROW EXECUTE FUNCTION private.scanner_validate_activity_metadata();
CREATE OR REPLACE FUNCTION rewards_private.capture_scanner_activity()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid; stamp timestamptz; d date; old_receipt rewards.scanner_activity_receipts%ROWTYPE;
 ids text[]; matches integer; selected_day date; explicit_day boolean:=false; historical boolean:=false; day_start timestamptz; day_end timestamptz; cutoff date; started_at timestamptz; new_status text:='pending'; detail jsonb;
BEGIN
 -- Trigger only on the already RLS-authorized approved review. Never trust a client timestamp.
 actor:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
 IF actor IS NULL OR actor<>NEW.reviewer_id OR NEW.status<>'approved' THEN RETURN NEW; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='active') THEN RETURN NEW; END IF;
 stamp:=clock_timestamp(); d:=(stamp AT TIME ZONE 'Asia/Tehran')::date;
 SELECT u.activity_date INTO selected_day FROM public.plato_id_scanner_uploads u WHERE u.id=NEW.scan_id AND u.status='needs_review' AND u.ocr_result<>'{}'::jsonb;
 explicit_day:=selected_day IS NOT NULL;
 IF explicit_day THEN d:=selected_day; END IF;
 historical:=explicit_day AND d<(stamp AT TIME ZONE 'Asia/Tehran')::date;
 day_start:=d::timestamp AT TIME ZONE 'Asia/Tehran'; day_end:=(d+1)::timestamp AT TIME ZONE 'Asia/Tehran';
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.scanner.scan:'||NEW.scan_id::text,0));
 SELECT * INTO old_receipt FROM rewards.scanner_activity_receipts WHERE scan_id=NEW.scan_id ORDER BY revision DESC LIMIT 1;
 IF FOUND THEN
   IF old_receipt.activity_date<>d OR old_receipt.status<>'pending' THEN
      d:=old_receipt.activity_date; new_status:='review'; detail:=jsonb_build_object('reason','revision_after_day_or_processing');
   ELSE
      UPDATE rewards.scanner_activity_receipts SET status='superseded' WHERE review_id=old_receipt.review_id AND status='pending';
      IF NOT FOUND THEN new_status:='review'; detail:=jsonb_build_object('reason','revision_during_processing'); END IF;
   END IF;
 ELSIF NEW.revision<>1 THEN
   new_status:='review'; detail:=jsonb_build_object('reason','pre_activation_review');
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.plato_id_scanner_uploads u WHERE u.id=NEW.scan_id AND u.status='needs_review' AND u.ocr_result<>'{}'::jsonb) THEN
   new_status:='review'; detail:=jsonb_build_object('reason','no_server_ocr_evidence');
 END IF;
 IF explicit_day THEN
   SELECT a.instant_day,a.started_at INTO cutoff,started_at FROM rewards.independent_source_activation a WHERE singleton;
 END IF;
 IF explicit_day AND (cutoff IS NULL OR started_at IS NULL OR (historical AND day_start<started_at) OR d<cutoff OR d>(stamp AT TIME ZONE 'Asia/Tehran')::date) THEN
   new_status:='review'; detail:=jsonb_build_object('reason','activity_date_outside_activation');
 END IF;
 SELECT coalesce(array_agg(x ORDER BY x COLLATE "C"),ARRAY[]::text[]) INTO ids
 FROM (SELECT DISTINCT lower(regexp_replace(btrim(v),'^@','')) AS x
       FROM jsonb_array_elements_text(NEW.canonical_ids) v) s
 WHERE length(x) BETWEEN 1 AND 80 AND left(x,1)<>'@' AND x !~ '[[:space:][:cntrl:]]';
 SELECT count(DISTINCT l.normalized_id) INTO matches FROM rewards.identity_links l
 JOIN rewards.players m ON m.id=l.player_id WHERE m.status='active' AND l.normalized_id=ANY(ids)
 AND ((historical AND l.valid_from<=day_start AND l.verified_at<=day_start AND (l.valid_until IS NULL OR l.valid_until>=day_end)) OR (NOT historical AND l.valid_from<=stamp AND l.verified_at<=stamp AND (l.valid_until IS NULL OR l.valid_until>stamp)));
 INSERT INTO rewards.scanner_activity_receipts(review_id,scan_id,revision,received_at,activity_date,normalized_ids,matched_count,status,result,explicit_activity_date)
 VALUES(NEW.id,NEW.scan_id,NEW.revision,stamp,d,ids,matches,new_status,detail,explicit_day);
 RETURN NEW;
END $function$;
CREATE OR REPLACE FUNCTION rewards.instant_evidence_time(p_day date, p_source text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE stamp timestamptz; cutoff date; started timestamptz; source_id uuid; explicit_day boolean;
BEGIN
 SELECT a.instant_day,a.started_at INTO cutoff,started FROM rewards.independent_source_activation a WHERE singleton;
 IF p_day IS NULL OR cutoff IS NULL OR p_day<cutoff OR p_day>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date THEN RETURN NULL; END IF;
 IF p_source ~ '^scanner:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
   source_id:=substring(p_source FROM 9)::uuid;
   SELECT r.received_at,r.explicit_activity_date INTO stamp,explicit_day FROM rewards.scanner_activity_receipts r WHERE r.review_id=source_id AND r.activity_date=p_day AND r.status IN ('pending','failed','processed');
   IF explicit_day AND p_day<(stamp AT TIME ZONE 'Asia/Tehran')::date THEN RETURN NULL; END IF;
 ELSIF p_source ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
   source_id:=p_source::uuid;
   SELECT r.received_at INTO stamp FROM public.plato_land_active_ids_reports r
     JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
     WHERE r.id=source_id AND c.gregorian_date=p_day;
 ELSE RETURN NULL; END IF;
 IF stamp IS NULL OR stamp<started OR stamp>clock_timestamp() OR (stamp AT TIME ZONE 'Asia/Tehran')::date<p_day THEN RETURN NULL; END IF;
 RETURN least(stamp,((p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran')-interval '1 microsecond');
END $function$;
CREATE OR REPLACE FUNCTION rewards.award_daily_candidate(p_event uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; a timestamptz; b timestamptz; n bigint; k text; mode_now text; instant_at timestamptz; trusted_backfill boolean;
BEGIN
SELECT mode INTO mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
IF mode_now IS DISTINCT FROM 'active' THEN RETURN 0; END IF;
SELECT * INTO e FROM rewards.activity_events WHERE id=p_event AND event_type='daily_activity' AND status='eligible' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Invalid event'; END IF;
PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Inactive player'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
IF EXISTS(SELECT 1 FROM rewards.late_event_reviews WHERE event_id=e.id AND rejected_at IS NOT NULL) THEN RETURN 0; END IF;
k:='daily-award:'||e.id;
IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key=k OR (event_id=e.id AND delta_earned>0)) THEN RETURN 0; END IF;
a:=e.activity_date::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(e.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran';
instant_at:=rewards.instant_evidence_time(e.activity_date,e.source_ref);
IF b>now() AND instant_at IS NULL THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND ((instant_at IS NULL AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b)) OR (instant_at IS NOT NULL AND rv.effective_from<=instant_at AND (rv.effective_until IS NULL OR rv.effective_until>instant_at))) FOR SHARE OF rv,r;
IF NOT FOUND OR v.frequency<>'daily' OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule requires review'; END IF;
-- The normal late-event review gate remains for all other evidence.
-- New, explicitly dated, approved scanner receipts can add missing activity
-- without moving/reversing existing awards; existing period caps still apply.
SELECT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts r
 WHERE e.source_ref='scanner:'||r.review_id::text AND r.explicit_activity_date
 AND r.activity_date=e.activity_date AND r.status IN ('pending','failed')
 AND r.activity_date<(r.received_at AT TIME ZONE 'Asia/Tehran')::date)
 INTO trusted_backfill;
BEGIN
IF NOT trusted_backfill THEN PERFORM rewards.guard_late_daily(e.player_id,e.activity_date); END IF;
EXCEPTION WHEN raise_exception THEN
IF SQLERRM<>'Late event requires review' THEN RAISE; END IF;
INSERT INTO rewards.late_event_reviews(event_id,reason) VALUES(e.id,'Late event requires review') ON CONFLICT DO NOTHING;
RETURN 0;
END;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,k,n,n,0,0,'Daily activity award',NULL,e.id,v.id);
RETURN n;
END; $function$;
-- Keep private reward functions inaccessible even on databases with permissive defaults.
REVOKE ALL ON FUNCTION rewards.award_daily_candidate(uuid),rewards.instant_evidence_time(date,text) FROM PUBLIC,anon,authenticated;
COMMIT;
