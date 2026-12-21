-- CM111: approved Scanner reviews and authenticated Telegram reports are independent.
-- Do not replay old scans or reports; no wallet/catalog/budget/scoring change.
BEGIN;
CREATE ROLE rewards_scanner_intake NOLOGIN NOINHERIT NOBYPASSRLS;
GRANT rewards_scanner_intake TO postgres;
GRANT USAGE ON SCHEMA public,rewards,rewards_private TO rewards_scanner_intake;
GRANT CREATE ON SCHEMA rewards_private TO rewards_scanner_intake;
CREATE TABLE rewards.scanner_activity_receipts (
 review_id uuid PRIMARY KEY REFERENCES public.plato_id_scanner_review_revisions(id),
 scan_id uuid NOT NULL REFERENCES public.plato_id_scanner_uploads(id),
 revision integer NOT NULL CHECK(revision>0),
 received_at timestamptz NOT NULL,
 activity_date date NOT NULL,
 normalized_ids text[] NOT NULL,
 matched_count integer NOT NULL CHECK(matched_count>=0),
 status text NOT NULL CHECK(status IN ('pending','processed','failed','superseded','review')),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 4),
 last_run_at timestamptz,
 result jsonb,
 error_state text,
 UNIQUE(scan_id,revision)
);
CREATE INDEX scanner_activity_due_idx ON rewards.scanner_activity_receipts(activity_date,received_at) WHERE status IN ('pending','failed');
ALTER TABLE rewards.scanner_activity_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.scanner_activity_receipts FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT,INSERT(review_id,scan_id,revision,received_at,activity_date,normalized_ids,matched_count,status,result),UPDATE(status) ON rewards.scanner_activity_receipts TO rewards_scanner_intake;
CREATE POLICY scanner_intake_read ON rewards.scanner_activity_receipts FOR SELECT TO rewards_scanner_intake USING(true);
CREATE POLICY scanner_intake_insert ON rewards.scanner_activity_receipts FOR INSERT TO rewards_scanner_intake WITH CHECK(status IN ('pending','review') AND attempts=0);
CREATE POLICY scanner_intake_supersede ON rewards.scanner_activity_receipts FOR UPDATE TO rewards_scanner_intake USING(status='pending') WITH CHECK(status='superseded');
GRANT SELECT,UPDATE(status,attempts,last_run_at,result,error_state) ON rewards.scanner_activity_receipts TO rewards_report_worker;
CREATE POLICY scanner_worker_read ON rewards.scanner_activity_receipts FOR SELECT TO rewards_report_worker USING(true);
CREATE POLICY scanner_worker_update ON rewards.scanner_activity_receipts FOR UPDATE TO rewards_report_worker USING(status IN ('pending','failed')) WITH CHECK(status IN ('processed','failed'));
GRANT SELECT(normalized_id,player_id,valid_from,valid_until,verified_at) ON rewards.identity_links TO rewards_scanner_intake;
GRANT SELECT(id,status) ON rewards.players TO rewards_scanner_intake;
GRANT SELECT(id,mode) ON rewards.system_settings TO rewards_scanner_intake;
GRANT SELECT(id,status,ocr_result) ON public.plato_id_scanner_uploads TO rewards_scanner_intake;
CREATE POLICY scanner_intake_verified_upload_read ON public.plato_id_scanner_uploads FOR SELECT TO rewards_scanner_intake USING(status='needs_review' AND ocr_result<>'{}'::jsonb);
CREATE POLICY scanner_intake_link_read ON rewards.identity_links FOR SELECT TO rewards_scanner_intake USING(true);
CREATE POLICY scanner_intake_member_read ON rewards.players FOR SELECT TO rewards_scanner_intake USING(true);
CREATE POLICY scanner_intake_mode_read ON rewards.system_settings FOR SELECT TO rewards_scanner_intake USING(true);

CREATE FUNCTION rewards_private.capture_scanner_activity() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE actor uuid; stamp timestamptz; d date; old_receipt rewards.scanner_activity_receipts%ROWTYPE;
 ids text[]; matches integer; new_status text:='pending'; detail jsonb;
BEGIN
 -- Trigger only on the already RLS-authorized approved review. Never trust a client timestamp.
 actor:=coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid;
 IF actor IS NULL OR actor<>NEW.reviewer_id OR NEW.status<>'approved' THEN RETURN NEW; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='active') THEN RETURN NEW; END IF;
 stamp:=clock_timestamp(); d:=(stamp AT TIME ZONE 'Asia/Tehran')::date;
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
 SELECT coalesce(array_agg(x ORDER BY x COLLATE "C"),ARRAY[]::text[]) INTO ids
 FROM (SELECT DISTINCT lower(regexp_replace(btrim(v),'^@','')) AS x
       FROM jsonb_array_elements_text(NEW.canonical_ids) v) s
 WHERE length(x) BETWEEN 1 AND 80 AND left(x,1)<>'@' AND x !~ '[[:space:][:cntrl:]]';
 SELECT count(DISTINCT l.normalized_id) INTO matches FROM rewards.identity_links l
 JOIN rewards.players m ON m.id=l.player_id WHERE m.status='active' AND l.normalized_id=ANY(ids)
 AND l.valid_from<=stamp AND l.verified_at<=stamp AND (l.valid_until IS NULL OR l.valid_until>stamp);
 INSERT INTO rewards.scanner_activity_receipts(review_id,scan_id,revision,received_at,activity_date,normalized_ids,matched_count,status,result)
 VALUES(NEW.id,NEW.scan_id,NEW.revision,stamp,d,ids,matches,new_status,detail);
 RETURN NEW;
END $$;
ALTER FUNCTION rewards_private.capture_scanner_activity() OWNER TO rewards_scanner_intake;
REVOKE ALL ON FUNCTION rewards_private.capture_scanner_activity() FROM PUBLIC,anon,authenticated,service_role;
REVOKE CREATE ON SCHEMA rewards_private FROM rewards_scanner_intake;
CREATE TRIGGER cm111_scanner_activity_after_review AFTER INSERT ON public.plato_id_scanner_review_revisions
 FOR EACH ROW EXECUTE FUNCTION rewards_private.capture_scanner_activity();

-- Existing report worker needs row locks but must never modify these protected records.
GRANT UPDATE(id) ON rewards.system_settings TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.system_settings FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.system_settings AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(id) ON rewards.players TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.players FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.players AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(id) ON rewards.scoring_rules TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.scoring_rules FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.scoring_rules AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(id) ON rewards.scoring_rule_versions TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.scoring_rule_versions FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.scoring_rule_versions AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(normalized_id) ON rewards.daily_identity_claims TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.daily_identity_claims FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.daily_identity_claims AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(bot_id) ON rewards.trusted_report_sources TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON rewards.trusted_report_sources FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON rewards.trusted_report_sources AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
GRANT UPDATE(id) ON public.plato_land_active_ids_reports TO rewards_report_worker;
CREATE POLICY cm111_worker_row_lock ON public.plato_land_active_ids_reports FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE POLICY cm111_worker_no_write ON public.plato_land_active_ids_reports AS RESTRICTIVE FOR UPDATE TO rewards_report_worker USING(true) WITH CHECK(false);
CREATE OR REPLACE FUNCTION rewards.ingest_daily_candidate(p_id text, p_day date, p_source text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE a timestamptz; b timestamptz; p uuid; n integer;
BEGIN
IF p_day IS NULL OR p_id IS NULL OR btrim(p_id)='' OR p_source IS NULL OR btrim(p_source)='' THEN RAISE EXCEPTION 'Invalid input'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RETURN 'review'; END IF;
-- Same lock as CM110's profile identity writer; no identity write privilege needed.
PERFORM pg_advisory_xact_lock(hashtextextended('rewards.identity_links',0));
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a);
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<=a AND (l.valid_until IS NULL OR l.valid_until>=b) AND l.verified_at<=a AND u.created_at<=a AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $function$
;

-- Existing Telegram receipt validation and within-source conflicting-report protection stays intact;
-- a native Telegram report and a verified manually forwarded Scanner report may contain different IDs.
CREATE OR REPLACE FUNCTION rewards.process_daily_report(p_report uuid, p_day date, p_verified_archive_date text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE; x text; outcome text; n integer:=0;
BEGIN
PERFORM rewards.validate_report_source(p_report);
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR p_day IS NULL OR r.archive_date IS DISTINCT FROM p_verified_archive_date OR r.archive_date IS NULL OR r.plato_ids IS NULL OR r.declared_count IS DISTINCT FROM cardinality(r.plato_ids) OR EXISTS(SELECT 1 FROM unnest(r.plato_ids) z WHERE z IS NULL OR btrim(z)='') OR (SELECT count(DISTINCT lower(btrim(z))) FROM unnest(r.plato_ids) z)<>r.declared_count THEN RAISE EXCEPTION 'Invalid report'; END IF;
IF p_day IS DISTINCT FROM rewards.resolve_archive_date(r.archive_date) THEN RAISE EXCEPTION 'Date mismatch'; END IF;
PERFORM pg_advisory_xact_lock(hashtextextended('rewards.activity.day:'||p_day::text,0));
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.archive_date=r.archive_date AND t.id<>r.id AND (t.scanner_delivery_id IS NULL)=(r.scanner_delivery_id IS NULL) AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY 1) IS DISTINCT FROM ARRAY(SELECT lower(btrim(z)) FROM unnest(r.plato_ids) z ORDER BY 1)) THEN RAISE EXCEPTION 'Conflicting reports'; END IF;
FOREACH x IN ARRAY r.plato_ids LOOP
outcome:=rewards.ingest_daily_candidate(regexp_replace(btrim(x),'^@',''),p_day,p_report::text);
IF outcome='review' THEN PERFORM rewards.queue_daily_review(p_report,x,p_day,'Eligibility unresolved'); ELSIF outcome='eligible' THEN n:=n+1; END IF;
END LOOP;
RETURN n;
END; $function$;

CREATE OR REPLACE FUNCTION public.rewards_import_scanner_forward(p_report_version_id uuid, p_archive_date text, p_declared_count integer, p_source_bot_id bigint, p_sender_telegram_id bigint, p_telegram_update_id bigint)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE delivery uuid; ids text[]; existing_id uuid;
BEGIN
  IF p_report_version_id IS NULL OR p_archive_date IS NULL OR p_declared_count IS NULL OR p_declared_count<1
     OR p_source_bot_id IS NULL OR p_source_bot_id<1 OR p_sender_telegram_id IS NULL
     OR p_telegram_update_id IS NULL OR p_telegram_update_id<0
     OR NOT EXISTS(SELECT 1 FROM rewards.trusted_report_sources t WHERE t.sender_id=p_sender_telegram_id AND t.enabled)
  THEN RETURN 'invalid'; END IF;
  SELECT d.id,a.plato_ids INTO delivery,ids
  FROM public.plato_id_scanner_telegram_deliveries d
  CROSS JOIN LATERAL rewards.scanner_forward_archive(d.id) a
  WHERE d.report_version_id=p_report_version_id AND a.source_bot_id=p_source_bot_id
    AND a.archive_date=p_archive_date AND cardinality(a.plato_ids)=p_declared_count
  ORDER BY d.sent_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN 'invalid'; END IF;
  LOCK TABLE public.plato_land_active_ids_reports IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
    WHERE t.archive_date=p_archive_date AND t.scanner_delivery_id IS NOT NULL
    AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY lower(btrim(z)) COLLATE "C") IS DISTINCT FROM ids)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
    WHERE t.telegram_update_id=p_telegram_update_id AND t.scanner_delivery_id IS DISTINCT FROM delivery)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.scanner_delivery_id=delivery)
    OR EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
      WHERE t.archive_date=p_archive_date AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY lower(btrim(z)) COLLATE "C")=ids AND (t.scanner_delivery_id IS NOT NULL OR EXISTS(
        SELECT 1 FROM rewards.trusted_report_sources s WHERE s.bot_id=t.source_bot_id AND s.sender_id=t.sender_telegram_id AND s.enabled)))
  THEN RETURN 'duplicate'; END IF;
  INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id,scanner_delivery_id)
  VALUES(p_archive_date,p_declared_count,ids,p_source_bot_id,p_sender_telegram_id,p_telegram_update_id,delivery)
  ON CONFLICT DO NOTHING RETURNING id INTO existing_id;
  IF existing_id IS NULL THEN RETURN 'conflict'; END IF;
  RETURN 'accepted';
END;
$function$;

CREATE FUNCTION rewards_scheduler.run_due_scanner_activity() RETURNS integer
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE r rewards.scanner_activity_receipts%ROWTYPE; x text; outcome text; e uuid;
 eligible integer; duplicated integer; unresolved integer; awarded bigint; err text; n integer:=0;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 FOR r IN SELECT * FROM rewards.scanner_activity_receipts q
   WHERE q.status IN ('pending','failed') AND q.attempts<4
     AND ((q.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran')+interval '15 minutes'<=clock_timestamp()
     AND (q.last_run_at IS NULL OR q.last_run_at<=clock_timestamp()-interval '5 minutes')
   ORDER BY q.activity_date,q.received_at,q.review_id LIMIT 100 FOR UPDATE SKIP LOCKED
 LOOP
   PERFORM pg_advisory_xact_lock(hashtextextended('rewards.activity.day:'||r.activity_date::text,0));
   eligible:=0; duplicated:=0; unresolved:=0; awarded:=0;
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
     n:=n+1;
   EXCEPTION WHEN OTHERS THEN
     GET STACKED DIAGNOSTICS err=RETURNED_SQLSTATE;
     UPDATE rewards.scanner_activity_receipts SET status='failed',attempts=attempts+1,last_run_at=clock_timestamp(),error_state=err WHERE review_id=r.review_id;
   END;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION rewards_scheduler.run_due_scanner_activity() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards_scheduler.run_due_scanner_activity() TO rewards_report_worker;

-- Poll new Telegram receipts independently, including reports received after the original nightly window.
-- No replay of pre-release receipts. Existing trusted-source checks, job history and retry limits remain mandatory.
CREATE TABLE rewards.independent_source_activation(singleton boolean PRIMARY KEY CHECK(singleton),started_at timestamptz NOT NULL);
INSERT INTO rewards.independent_source_activation VALUES(true,clock_timestamp());
ALTER TABLE rewards.independent_source_activation ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.independent_source_activation FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON rewards.independent_source_activation TO rewards_report_worker;
CREATE POLICY telegram_new_read ON rewards.independent_source_activation FOR SELECT TO rewards_report_worker USING(true);
CREATE FUNCTION rewards_scheduler.run_new_telegram_activity() RETURNS integer
LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
DECLARE candidate record; n integer:=0;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 FOR candidate IN SELECT r.id FROM public.plato_land_active_ids_reports r
  JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
  JOIN rewards.independent_source_activation a ON a.singleton AND r.received_at>=a.started_at
  LEFT JOIN rewards.report_job_runs j ON j.report_id=r.id
  WHERE ((c.gregorian_date+1)::timestamp AT TIME ZONE 'Asia/Tehran')+interval '15 minutes'<=clock_timestamp()
    AND (j.report_id IS NULL OR (j.status='failed' AND j.attempts-j.generation_start_attempt<4 AND j.last_run_at<=clock_timestamp()-interval '5 minutes'))
  ORDER BY c.gregorian_date,r.received_at,r.id LIMIT 100
 LOOP
   IF rewards.retry_report_candidate(candidate.id,4,interval '5 minutes') IN ('processed','failed') THEN n:=n+1; END IF;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION rewards_scheduler.run_new_telegram_activity() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards_scheduler.run_new_telegram_activity() TO rewards_report_worker;
SELECT cron.schedule('rewards_scanner_independent','* * * * *','SET ROLE rewards_report_worker; SELECT rewards_scheduler.run_due_scanner_activity();');
SELECT cron.schedule('rewards_telegram_independent','* * * * *','SET ROLE rewards_report_worker; SELECT rewards_scheduler.run_new_telegram_activity();');
COMMIT;
