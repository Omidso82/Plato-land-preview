-- CM112: owner-approved immediate daily activity credit, single shared daily cap.
-- No pre-cutover-day retroactive scoring; pending current-day CM111 evidence may settle.
BEGIN;
ALTER TABLE rewards.independent_source_activation ADD COLUMN instant_started_at timestamptz, ADD COLUMN instant_day date;
UPDATE rewards.independent_source_activation SET instant_started_at=clock_timestamp(),instant_day=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date WHERE singleton;
ALTER TABLE rewards.independent_source_activation ALTER COLUMN instant_started_at SET NOT NULL,ALTER COLUMN instant_day SET NOT NULL;

-- Only an existing CM111 receipt with auditable provenance can use the new policy.
-- For an archive arriving later, never match to a player who linked AFTER its activity day.
CREATE FUNCTION rewards.instant_evidence_time(p_day date,p_source text) RETURNS timestamptz
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE stamp timestamptz; cutoff date; started timestamptz; source_id uuid;
BEGIN
 SELECT a.instant_day,a.started_at INTO cutoff,started FROM rewards.independent_source_activation a WHERE singleton;
 IF p_day IS NULL OR cutoff IS NULL OR p_day<cutoff OR p_day>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date THEN RETURN NULL; END IF;
 IF p_source ~ '^scanner:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
   source_id:=substring(p_source FROM 9)::uuid;
   SELECT r.received_at INTO stamp FROM rewards.scanner_activity_receipts r WHERE r.review_id=source_id AND r.activity_date=p_day AND r.status IN ('pending','failed','processed');
 ELSIF p_source ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
   source_id:=p_source::uuid;
   SELECT r.received_at INTO stamp FROM public.plato_land_active_ids_reports r
     JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
     WHERE r.id=source_id AND c.gregorian_date=p_day;
 ELSE RETURN NULL; END IF;
 IF stamp IS NULL OR stamp<started OR stamp>clock_timestamp() OR (stamp AT TIME ZONE 'Asia/Tehran')::date<p_day THEN RETURN NULL; END IF;
 RETURN least(stamp,((p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran')-interval '1 microsecond');
END $$;
REVOKE ALL ON FUNCTION rewards.instant_evidence_time(date,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards.instant_evidence_time(date,text) TO rewards_report_worker;

CREATE OR REPLACE FUNCTION rewards.ingest_daily_candidate(p_id text, p_day date, p_source text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE a timestamptz; b timestamptz; p uuid; n integer; instant_at timestamptz;
BEGIN
IF p_day IS NULL OR p_id IS NULL OR btrim(p_id)='' OR p_source IS NULL OR btrim(p_source)='' THEN RAISE EXCEPTION 'Invalid input'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
instant_at:=rewards.instant_evidence_time(p_day,p_source);
IF b>now() AND instant_at IS NULL THEN RETURN 'review'; END IF;
-- Same lock as CM110's profile identity writer; no identity write privilege needed.
PERFORM pg_advisory_xact_lock(hashtextextended('rewards.identity_links',0));
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND ((instant_at IS NULL AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a)) OR (instant_at IS NOT NULL AND l.valid_from<=instant_at AND (l.valid_until IS NULL OR l.valid_until>instant_at)));
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND ((instant_at IS NULL AND l.valid_from<=a AND (l.valid_until IS NULL OR l.valid_until>=b) AND l.verified_at<=a AND u.created_at<=a) OR (instant_at IS NOT NULL AND l.valid_from<=instant_at AND (l.valid_until IS NULL OR l.valid_until>instant_at) AND l.verified_at<=instant_at AND u.created_at<=instant_at)) AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
-- A transferred ID cannot credit a second player on the same day. Preserve the first claim.
IF EXISTS(SELECT 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id<>p) THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $function$
;


CREATE OR REPLACE FUNCTION rewards.award_daily_candidate(p_event uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; a timestamptz; b timestamptz; n bigint; k text; mode_now text; instant_at timestamptz;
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
BEGIN
PERFORM rewards.guard_late_daily(e.player_id,e.activity_date);
EXCEPTION WHEN raise_exception THEN
IF SQLERRM<>'Late event requires review' THEN RAISE; END IF;
INSERT INTO rewards.late_event_reviews(event_id,reason) VALUES(e.id,'Late event requires review') ON CONFLICT DO NOTHING;
RETURN 0;
END;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,k,n,n,0,0,'Daily activity award',NULL,e.id,v.id);
RETURN n;
END; $function$;

CREATE OR REPLACE FUNCTION rewards.run_daily_report_candidate(p_report uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE; d date; n integer; e uuid; awarded bigint:=0; m text;
BEGIN
SELECT mode INTO STRICT m FROM rewards.system_settings WHERE id=1 FOR SHARE;
IF m<>'active' THEN RETURN jsonb_build_object('status','paused_or_test'); END IF;
PERFORM rewards.validate_report_source(p_report);
SELECT * INTO STRICT r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
d:=rewards.resolve_archive_date(r.archive_date);
IF d>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date OR ((d+1)::timestamp AT TIME ZONE 'Asia/Tehran'>clock_timestamp() AND rewards.instant_evidence_time(d,p_report::text) IS NULL) THEN RETURN jsonb_build_object('status','day_incomplete'); END IF;
n:=rewards.process_daily_report(p_report,d,r.archive_date);
FOR e IN SELECT id FROM rewards.activity_events WHERE event_type='daily_activity' AND activity_date=d AND source_ref=p_report::text AND status='eligible' ORDER BY player_id,id LOOP
awarded:=awarded+rewards.award_daily_candidate(e);
END LOOP;
RETURN jsonb_build_object('status','processed','new_events',n,'awarded',awarded);
END $function$;


-- Synchronous Scanner delivery, reused by the existing minute-by-minute recovery worker.
CREATE FUNCTION rewards_scheduler.process_scanner_receipt(p_review uuid) RETURNS boolean
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE r rewards.scanner_activity_receipts%ROWTYPE; x text; outcome text; e uuid;
 eligible integer:=0; duplicated integer:=0; unresolved integer:=0; awarded bigint:=0; err text;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN false; END IF;
 SELECT * INTO r FROM rewards.scanner_activity_receipts q WHERE q.review_id=p_review AND q.status IN ('pending','failed') AND q.attempts<4
   AND (q.last_run_at IS NULL OR q.last_run_at<=clock_timestamp()-interval '5 minutes')
   AND (rewards.instant_evidence_time(q.activity_date,'scanner:'||q.review_id::text) IS NOT NULL
       OR ((q.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran')+interval '15 minutes'<=clock_timestamp())
   FOR UPDATE SKIP LOCKED;
 IF NOT FOUND THEN RETURN false; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.activity.day:'||r.activity_date::text,0));
 BEGIN
   FOREACH x IN ARRAY r.normalized_ids LOOP
     outcome:=rewards.ingest_daily_candidate(x,r.activity_date,'scanner:'||r.review_id::text);
     IF outcome='eligible' THEN eligible:=eligible+1;
     ELSIF outcome='duplicate' THEN duplicated:=duplicated+1;
     ELSE unresolved:=unresolved+1; END IF;
   END LOOP;
   FOR e IN SELECT id FROM rewards.activity_events WHERE source_ref='scanner:'||r.review_id::text
     AND event_type='daily_activity' AND activity_date=r.activity_date AND status='eligible' ORDER BY player_id,id
   LOOP awarded:=awarded+rewards.award_daily_candidate(e); END LOOP;
   UPDATE rewards.scanner_activity_receipts SET status='processed',attempts=attempts+1,last_run_at=clock_timestamp(),
     result=jsonb_build_object('eligible',eligible,'duplicate',duplicated,'review',unresolved,'awarded',awarded),error_state=NULL WHERE review_id=r.review_id;
   RETURN true;
 EXCEPTION WHEN OTHERS THEN
   GET STACKED DIAGNOSTICS err=RETURNED_SQLSTATE;
   UPDATE rewards.scanner_activity_receipts SET status='failed',attempts=attempts+1,last_run_at=clock_timestamp(),error_state=err WHERE review_id=r.review_id;
   RETURN false;
 END;
END $$;
REVOKE ALL ON FUNCTION rewards_scheduler.process_scanner_receipt(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards_scheduler.process_scanner_receipt(uuid) TO rewards_report_worker;
CREATE OR REPLACE FUNCTION rewards_scheduler.run_due_scanner_activity() RETURNS integer
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE candidate uuid; n integer:=0;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 FOR candidate IN SELECT q.review_id FROM rewards.scanner_activity_receipts q
   WHERE q.status IN ('pending','failed') AND q.attempts<4
     AND (q.last_run_at IS NULL OR q.last_run_at<=clock_timestamp()-interval '5 minutes')
     AND (rewards.instant_evidence_time(q.activity_date,'scanner:'||q.review_id::text) IS NOT NULL
          OR ((q.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran')+interval '15 minutes'<=clock_timestamp())
   ORDER BY q.activity_date,q.received_at,q.review_id LIMIT 100 FOR UPDATE SKIP LOCKED
 LOOP
   IF rewards_scheduler.process_scanner_receipt(candidate) THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $$;
CREATE OR REPLACE FUNCTION rewards_scheduler.run_new_telegram_activity() RETURNS integer
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE candidate record; n integer:=0;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 FOR candidate IN SELECT r.id FROM public.plato_land_active_ids_reports r
  JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
  JOIN rewards.independent_source_activation a ON a.singleton AND r.received_at>=a.started_at
  LEFT JOIN rewards.report_job_runs j ON j.report_id=r.id
  WHERE (rewards.instant_evidence_time(c.gregorian_date,r.id::text) IS NOT NULL OR ((c.gregorian_date+1)::timestamp AT TIME ZONE 'Asia/Tehran')+interval '15 minutes'<=clock_timestamp())
    AND (j.report_id IS NULL OR (j.status='failed' AND j.attempts-j.generation_start_attempt<4 AND j.last_run_at<=clock_timestamp()-interval '5 minutes'))
  ORDER BY c.gregorian_date,r.received_at,r.id LIMIT 100
 LOOP
   IF rewards.retry_report_candidate(candidate.id,4,interval '5 minutes') IN ('processed','failed') THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION rewards_scheduler.run_new_telegram_activity() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards_scheduler.run_new_telegram_activity() TO rewards_report_worker;

-- Triggers can only operate on just-inserted trusted receipt rows; role and RLS are unchanged.
-- On concurrent processing or transient failure, receipt is retained for existing retry worker.
GRANT CREATE ON SCHEMA rewards_scheduler TO rewards_report_worker;
CREATE FUNCTION rewards_scheduler.instant_scanner_receipt() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
BEGIN
 IF NEW.status='pending' AND rewards.instant_evidence_time(NEW.activity_date,'scanner:'||NEW.review_id::text) IS NOT NULL
  AND pg_try_advisory_xact_lock(hashtextextended('rewards.system.mode',0)) THEN
   BEGIN
    PERFORM rewards_scheduler.process_scanner_receipt(NEW.review_id);
   EXCEPTION WHEN OTHERS THEN NULL; -- retain receipt for independent retry; never forge a point
   END;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION rewards_scheduler.instant_scanner_receipt() OWNER TO rewards_report_worker;
REVOKE ALL ON FUNCTION rewards_scheduler.instant_scanner_receipt() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm112_instant_scanner_receipt AFTER INSERT ON rewards.scanner_activity_receipts FOR EACH ROW EXECUTE FUNCTION rewards_scheduler.instant_scanner_receipt();

CREATE FUNCTION rewards_scheduler.instant_telegram_receipt() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE d date;
BEGIN
 SELECT gregorian_date INTO d FROM rewards.persian_calendar WHERE archive_date=NEW.archive_date;
 IF rewards.instant_evidence_time(d,NEW.id::text) IS NOT NULL AND pg_try_advisory_xact_lock(hashtextextended('rewards.system.mode',0)) THEN
   BEGIN
    PERFORM rewards.retry_report_candidate(NEW.id,4,interval '5 minutes');
   EXCEPTION WHEN OTHERS THEN NULL; -- receipt remains for independent retry
   END;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION rewards_scheduler.instant_telegram_receipt() OWNER TO rewards_report_worker;
REVOKE ALL ON FUNCTION rewards_scheduler.instant_telegram_receipt() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm112_instant_telegram_receipt AFTER INSERT ON public.plato_land_active_ids_reports FOR EACH ROW EXECUTE FUNCTION rewards_scheduler.instant_telegram_receipt();
REVOKE CREATE ON SCHEMA rewards_scheduler FROM rewards_report_worker;
COMMIT;
