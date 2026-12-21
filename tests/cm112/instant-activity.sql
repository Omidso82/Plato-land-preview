\set ON_ERROR_STOP on
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE ROLE rewards_report_worker NOLOGIN NOBYPASSRLS;
CREATE SCHEMA rewards; CREATE SCHEMA rewards_private; CREATE SCHEMA rewards_scheduler; CREATE SCHEMA cron;
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$ SELECT 1::bigint $$;
CREATE TABLE public.plato_id_scanner_uploads(id uuid PRIMARY KEY,operator_id uuid,status text NOT NULL DEFAULT 'needs_review',ocr_result jsonb NOT NULL DEFAULT '{"ids":[]}'::jsonb);
ALTER TABLE public.plato_id_scanner_uploads ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.plato_id_scanner_review_revisions(id uuid PRIMARY KEY,scan_id uuid REFERENCES public.plato_id_scanner_uploads,revision integer,reviewer_id uuid,status text,canonical_ids jsonb,UNIQUE(scan_id,revision));
ALTER TABLE public.plato_id_scanner_review_revisions ENABLE ROW LEVEL SECURITY;
GRANT INSERT,SELECT ON public.plato_id_scanner_review_revisions TO authenticated;
CREATE POLICY scanner_actor ON public.plato_id_scanner_review_revisions TO authenticated USING(reviewer_id=current_setting('request.jwt.claim.sub',true)::uuid) WITH CHECK(reviewer_id=current_setting('request.jwt.claim.sub',true)::uuid AND status='approved');
CREATE TABLE rewards.players(id uuid PRIMARY KEY, status text, auth_user_id uuid);
CREATE TABLE rewards.identity_links(id uuid DEFAULT gen_random_uuid(),player_id uuid,auth_user_id uuid,normalized_id text,valid_from timestamptz,valid_until timestamptz,verified_at timestamptz);
CREATE TABLE rewards.auth_account_projection(id uuid PRIMARY KEY,created_at timestamptz,banned_until timestamptz);
CREATE TABLE rewards.system_settings(id integer PRIMARY KEY,mode text);
CREATE TABLE rewards.wallets(player_id uuid PRIMARY KEY,lifetime_earned bigint DEFAULT 0,available bigint DEFAULT 0 CHECK(available>=0),reserved bigint DEFAULT 0,spent bigint DEFAULT 0,updated_at timestamptz NOT NULL DEFAULT now(),CHECK(lifetime_earned=available+reserved+spent));
CREATE TABLE rewards.daily_identity_claims(normalized_id text,activity_date date,player_id uuid,PRIMARY KEY(normalized_id,activity_date));
CREATE TABLE rewards.activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid,event_type text,event_key text,activity_date date,source_ref text,status text,UNIQUE(player_id,event_type,event_key));
CREATE TABLE rewards.point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid,event_id uuid,rule_version_id uuid,operation_key text UNIQUE,delta_earned bigint,delta_available bigint,delta_reserved bigint,delta_spent bigint,reason text,actor_id uuid,created_at timestamptz DEFAULT now());
CREATE TABLE rewards.late_event_reviews(event_id uuid PRIMARY KEY,reason text,rejected_at timestamptz);
CREATE TABLE rewards.scoring_rules(id uuid PRIMARY KEY,rule_key text,enabled boolean);
CREATE TABLE rewards.scoring_rule_versions(id uuid PRIMARY KEY,rule_id uuid,points bigint,frequency text,cap bigint,conditions jsonb,effective_from timestamptz,effective_until timestamptz,daily_cap bigint,weekly_cap bigint,monthly_cap bigint);
CREATE TABLE rewards.persian_calendar(archive_date text PRIMARY KEY,gregorian_date date);
CREATE TABLE public.plato_land_active_ids_reports(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),archive_date text,declared_count integer,plato_ids text[],source_bot_id bigint,sender_telegram_id bigint,telegram_update_id bigint UNIQUE,received_at timestamptz DEFAULT clock_timestamp(),scanner_delivery_id uuid UNIQUE,UNIQUE(archive_date,plato_ids));
CREATE TABLE rewards.trusted_report_sources(bot_id bigint,sender_id bigint,enabled boolean);
CREATE TABLE public.plato_id_scanner_telegram_deliveries(id uuid PRIMARY KEY,report_version_id uuid,sent_at timestamptz);
CREATE FUNCTION rewards.scanner_forward_archive(uuid) RETURNS TABLE(archive_date text,source_bot_id bigint,plato_ids text[]) LANGUAGE sql AS $$ SELECT '1405-09-10'::text,123::bigint,ARRAY['gamma']::text[] $$;
CREATE TABLE rewards.report_job_runs(report_id uuid PRIMARY KEY,status text,attempts integer DEFAULT 1,last_run_at timestamptz DEFAULT clock_timestamp(),result jsonb,error_state text,retry_generation integer DEFAULT 0,generation_start_attempt integer DEFAULT 0);
CREATE TABLE rewards.daily_review_queue(report_id uuid,normalized_id text,activity_date date,reason text,PRIMARY KEY(report_id,normalized_id,activity_date));
CREATE OR REPLACE FUNCTION rewards.scanner_forward_provenance_matches(p_report uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT EXISTS(
    SELECT 1 FROM public.plato_land_active_ids_reports r
    CROSS JOIN LATERAL rewards.scanner_forward_archive(r.scanner_delivery_id) a
    WHERE r.id=p_report AND a.archive_date=r.archive_date
      AND a.source_bot_id=r.source_bot_id AND a.plato_ids=r.plato_ids
      AND cardinality(a.plato_ids)=r.declared_count
      AND EXISTS(SELECT 1 FROM rewards.trusted_report_sources t WHERE t.sender_id=r.sender_telegram_id AND t.enabled)
  );
$function$
;
CREATE OR REPLACE FUNCTION rewards.validate_report_source(p_report uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE;
BEGIN
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR r.source_bot_id IS NULL OR r.sender_telegram_id IS NULL OR r.telegram_update_id IS NULL OR r.received_at IS NULL THEN RAISE EXCEPTION 'Missing provenance'; END IF;
IF r.scanner_delivery_id IS NOT NULL THEN
  IF NOT rewards.scanner_forward_provenance_matches(p_report) THEN RAISE EXCEPTION 'Untrusted scanner receipt'; END IF;
ELSE
  PERFORM 1 FROM rewards.trusted_report_sources WHERE bot_id=r.source_bot_id AND sender_id=r.sender_telegram_id AND enabled FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Untrusted source'; END IF;
END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports x WHERE x.id<>r.id AND x.source_bot_id=r.source_bot_id AND x.telegram_update_id=r.telegram_update_id) THEN RAISE EXCEPTION 'Duplicate source update'; END IF;
END; $function$
;

CREATE OR REPLACE FUNCTION rewards.guard_late_daily(p_player uuid, p_day date)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
IF EXISTS(SELECT 1 FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id WHERE t.player_id=p_player AND e.event_type='daily_activity' AND e.activity_date>p_day AND t.operation_key LIKE 'daily-award:%') THEN RAISE EXCEPTION 'Late event requires review'; END IF;
END; $function$
;
CREATE OR REPLACE FUNCTION rewards.claim_daily_identity(p_id text, p_day date, p_player uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
INSERT INTO rewards.daily_identity_claims VALUES(lower(btrim(p_id)),p_day,p_player) ON CONFLICT DO NOTHING;
PERFORM 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id=p_player FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Conflicting daily owner'; END IF;
END; $function$
;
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
LOCK TABLE rewards.identity_links IN SHARE MODE;
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a);
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<=a AND (l.valid_until IS NULL OR l.valid_until>=b) AND l.verified_at<=a AND u.created_at<=a AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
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
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; a timestamptz; b timestamptz; n bigint; k text; mode_now text;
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
IF b>now() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b) FOR SHARE OF rv,r;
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
END; $function$
;
CREATE OR REPLACE FUNCTION rewards.report_mode_is_active()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE active boolean;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('rewards.system.mode',0));
  SELECT (mode='active') INTO active FROM rewards.system_settings WHERE id=1;
  RETURN coalesce(active,false);
END;
$function$
;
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
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.archive_date=r.archive_date AND t.id<>r.id AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY 1) IS DISTINCT FROM ARRAY(SELECT lower(btrim(z)) FROM unnest(r.plato_ids) z ORDER BY 1)) THEN RAISE EXCEPTION 'Conflicting reports'; END IF;
FOREACH x IN ARRAY r.plato_ids LOOP
outcome:=rewards.ingest_daily_candidate(x,p_day,p_report::text);
IF outcome='review' THEN PERFORM rewards.queue_daily_review(p_report,x,p_day,'Eligibility unresolved'); ELSIF outcome='eligible' THEN n:=n+1; END IF;
END LOOP;
RETURN n;
END; $function$
;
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
IF (d+1)::timestamp AT TIME ZONE 'Asia/Tehran'>clock_timestamp() THEN RETURN jsonb_build_object('status','day_incomplete'); END IF;
n:=rewards.process_daily_report(p_report,d,r.archive_date);
FOR e IN SELECT id FROM rewards.activity_events WHERE event_type='daily_activity' AND activity_date=d AND source_ref=p_report::text AND status='eligible' ORDER BY player_id,id LOOP
awarded:=awarded+rewards.award_daily_candidate(e);
END LOOP;
RETURN jsonb_build_object('status','processed','new_events',n,'awarded',awarded);
END $function$
;
CREATE OR REPLACE FUNCTION rewards.execute_report_job_candidate(p_report uuid)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE outcome jsonb; err text;
BEGIN
IF p_report IS NULL THEN RAISE EXCEPTION 'Missing report'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN 'busy'; END IF;
IF EXISTS(SELECT 1 FROM rewards.report_job_runs WHERE report_id=p_report AND status='processed') THEN RETURN 'already_processed'; END IF;
BEGIN
outcome:=rewards.run_daily_report_candidate(p_report);
EXCEPTION WHEN OTHERS THEN
GET STACKED DIAGNOSTICS err=RETURNED_SQLSTATE;
INSERT INTO rewards.report_job_runs(report_id,status,error_state) VALUES(p_report,'failed',err) ON CONFLICT(report_id) DO UPDATE SET status='failed',attempts=rewards.report_job_runs.attempts+1,last_run_at=clock_timestamp(),error_state=err;
RETURN 'failed';
END;
IF outcome->>'status'<>'processed' THEN RETURN outcome->>'status'; END IF;
INSERT INTO rewards.report_job_runs(report_id,status,result) VALUES(p_report,'processed',outcome) ON CONFLICT(report_id) DO UPDATE SET status='processed',attempts=rewards.report_job_runs.attempts+1,last_run_at=clock_timestamp(),result=outcome,error_state=NULL;
RETURN 'processed';
END $function$
;
CREATE OR REPLACE FUNCTION rewards.limit_daily_award(p_player uuid, p_version uuid, p_day date)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE v rewards.scoring_rule_versions%ROWTYPE; n bigint; w date; m date; z date;
BEGIN
SELECT * INTO v FROM rewards.scoring_rule_versions WHERE id=p_version FOR SHARE;
IF NOT FOUND OR p_day IS NULL OR v.cap IS NOT NULL THEN RAISE EXCEPTION 'Invalid or legacy cap configuration'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
n:=v.points;
IF v.daily_cap IS NOT NULL THEN n:=least(n,rewards.cap_remaining(p_player,v.rule_id,p_day,p_day+1,v.daily_cap)); END IF;
IF v.weekly_cap IS NOT NULL THEN w:=p_day-((extract(dow FROM p_day)::integer+1)%7); n:=least(n,rewards.cap_remaining(p_player,v.rule_id,w,w+7,v.weekly_cap)); END IF;
IF v.monthly_cap IS NOT NULL THEN
SELECT a.gregorian_date INTO m FROM rewards.persian_calendar c JOIN rewards.persian_calendar a ON left(a.archive_date,7)=left(c.archive_date,7) AND right(a.archive_date,2)='01' WHERE c.gregorian_date=p_day;
SELECT min(gregorian_date) INTO z FROM rewards.persian_calendar WHERE gregorian_date>m AND right(archive_date,2)='01';
IF m IS NULL OR z IS NULL THEN RAISE EXCEPTION 'Calendar coverage missing'; END IF;
n:=least(n,rewards.cap_remaining(p_player,v.rule_id,m,z,v.monthly_cap)); END IF;
RETURN n;
END; $function$
;
CREATE OR REPLACE FUNCTION rewards.post_delta(p_player uuid, p_key text, p_earned bigint, p_available bigint, p_reserved bigint, p_spent bigint, p_reason text, p_actor uuid, p_event uuid, p_version uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE old_row rewards.point_transactions%ROWTYPE; result_id uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key) = '' THEN RAISE EXCEPTION 'Operation key required'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found'; END IF;
 SELECT * INTO old_row FROM rewards.point_transactions WHERE operation_key=p_key;
 IF FOUND THEN
  IF ROW(old_row.player_id,old_row.delta_earned,old_row.delta_available,old_row.delta_reserved,old_row.delta_spent,old_row.reason,old_row.actor_id,old_row.event_id,old_row.rule_version_id)
   IS DISTINCT FROM ROW(p_player,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) THEN
   RAISE EXCEPTION 'Operation key conflict';
  END IF;
  RETURN old_row.id;
 END IF;
 INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,reason,actor_id,event_id,rule_version_id)
 VALUES(p_player,p_key,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) RETURNING id INTO result_id;
 UPDATE rewards.wallets SET lifetime_earned=lifetime_earned+p_earned, available=available+p_available,
 reserved=reserved+p_reserved, spent=spent+p_spent, updated_at=now() WHERE player_id=p_player;
 RETURN result_id;
END; $function$
;
CREATE OR REPLACE FUNCTION rewards.retry_report_candidate(p_report uuid, p_max_attempts integer, p_delay interval)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE j rewards.report_job_runs%ROWTYPE;
BEGIN
IF p_report IS NULL OR p_max_attempts IS NULL OR p_max_attempts NOT BETWEEN 1 AND 100 OR p_delay IS NULL OR p_delay<interval '1 minute' OR p_delay>interval '7 days' THEN RAISE EXCEPTION 'Invalid retry parameters' USING ERRCODE='22023'; END IF;
IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.report.job:'||p_report::text,0)) THEN RETURN 'busy'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RETURN 'paused_or_test'; END IF;
SELECT * INTO j FROM rewards.report_job_runs WHERE report_id=p_report;
IF FOUND THEN
IF j.status='processed' THEN RETURN 'already_processed'; END IF;
IF j.attempts-j.generation_start_attempt>=p_max_attempts THEN RETURN 'retry_exhausted'; END IF;
IF j.last_run_at+p_delay>clock_timestamp() THEN RETURN 'retry_wait'; END IF;
END IF;
RETURN rewards.execute_report_job_candidate(p_report);
END $function$
;
CREATE OR REPLACE FUNCTION rewards.resolve_archive_date(p_date text)
 RETURNS date
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE d date; BEGIN SELECT gregorian_date INTO d FROM rewards.persian_calendar WHERE archive_date=p_date; IF NOT FOUND THEN RAISE EXCEPTION 'Invalid or unsupported Persian date'; END IF; RETURN d; END; $function$
;
CREATE OR REPLACE FUNCTION rewards.queue_daily_review(p_report uuid, p_id text, p_day date, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
 IF p_id IS NULL OR btrim(p_id)='' OR p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Invalid review'; END IF;
 INSERT INTO rewards.daily_review_queue(report_id,normalized_id,activity_date,reason)
 VALUES(p_report,lower(btrim(p_id)),p_day,p_reason) ON CONFLICT DO NOTHING;
END; $function$
;
CREATE OR REPLACE FUNCTION rewards.cap_remaining(p_player uuid, p_rule uuid, p_start date, p_end date, p_cap bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE used numeric;
BEGIN
IF p_start IS NULL OR p_end IS NULL OR p_end<=p_start OR p_cap IS NULL OR p_cap<0 THEN RAISE EXCEPTION 'Invalid cap period'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
SELECT coalesce(sum(t.delta_earned),0) INTO used FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.activity_events e ON e.id=t.event_id WHERE t.player_id=p_player AND v.rule_id=p_rule AND e.activity_date>=p_start AND e.activity_date<p_end AND t.delta_earned>0;
RETURN greatest(0,p_cap-used)::bigint;
END; $function$
;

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
    WHERE t.archive_date=p_archive_date
    AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY lower(btrim(z)) COLLATE "C") IS DISTINCT FROM ids)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
    WHERE t.telegram_update_id=p_telegram_update_id AND t.scanner_delivery_id IS DISTINCT FROM delivery)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.scanner_delivery_id=delivery)
    OR EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
      WHERE t.archive_date=p_archive_date AND (t.scanner_delivery_id IS NOT NULL OR EXISTS(
        SELECT 1 FROM rewards.trusted_report_sources s WHERE s.bot_id=t.source_bot_id AND s.sender_id=t.sender_telegram_id AND s.enabled)))
  THEN RETURN 'duplicate'; END IF;
  INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id,scanner_delivery_id)
  VALUES(p_archive_date,p_declared_count,ids,p_source_bot_id,p_sender_telegram_id,p_telegram_update_id,delivery)
  ON CONFLICT DO NOTHING RETURNING id INTO existing_id;
  IF existing_id IS NULL THEN RETURN 'conflict'; END IF;
  RETURN 'accepted';
END;
$function$
;
-- Baseline worker rights; new table grants tested from migration directly.
GRANT USAGE ON SCHEMA public,rewards,rewards_scheduler TO rewards_report_worker;
GRANT SELECT ON ALL TABLES IN SCHEMA rewards TO rewards_report_worker;
GRANT SELECT ON public.plato_land_active_ids_reports TO rewards_report_worker;
GRANT INSERT ON rewards.activity_events,rewards.daily_identity_claims,rewards.point_transactions,rewards.daily_review_queue,rewards.late_event_reviews,rewards.report_job_runs TO rewards_report_worker;
GRANT UPDATE ON rewards.wallets,rewards.activity_events,rewards.report_job_runs TO rewards_report_worker;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rewards TO rewards_report_worker;
ALTER TABLE rewards.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.identity_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.system_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY worker_members ON rewards.players FOR SELECT TO rewards_report_worker USING(true);
CREATE POLICY worker_identity ON rewards.identity_links FOR SELECT TO rewards_report_worker USING(true);
CREATE POLICY worker_mode ON rewards.system_settings FOR SELECT TO rewards_report_worker USING(true);
ALTER TABLE rewards.scoring_rules ENABLE ROW LEVEL SECURITY; CREATE POLICY worker_read ON rewards.scoring_rules FOR SELECT TO rewards_report_worker USING(true);
ALTER TABLE rewards.scoring_rule_versions ENABLE ROW LEVEL SECURITY; CREATE POLICY worker_read ON rewards.scoring_rule_versions FOR SELECT TO rewards_report_worker USING(true);
ALTER TABLE rewards.daily_identity_claims ENABLE ROW LEVEL SECURITY; CREATE POLICY worker_read ON rewards.daily_identity_claims FOR SELECT TO rewards_report_worker USING(true);
ALTER TABLE rewards.trusted_report_sources ENABLE ROW LEVEL SECURITY; CREATE POLICY worker_read ON rewards.trusted_report_sources FOR SELECT TO rewards_report_worker USING(true);
ALTER TABLE public.plato_land_active_ids_reports ENABLE ROW LEVEL SECURITY; CREATE POLICY worker_read ON public.plato_land_active_ids_reports FOR SELECT TO rewards_report_worker USING(true);
CREATE POLICY worker_claim_insert ON rewards.daily_identity_claims FOR INSERT TO rewards_report_worker WITH CHECK(true);

INSERT INTO rewards.system_settings VALUES(1,'active');
INSERT INTO rewards.players VALUES
 ('00000000-0000-4000-8000-000000000001','active','00000000-0000-4000-8000-000000000011'),
 ('00000000-0000-4000-8000-000000000002','active','00000000-0000-4000-8000-000000000012'),
 ('00000000-0000-4000-8000-000000000003','active','00000000-0000-4000-8000-000000000013');
INSERT INTO rewards.auth_account_projection SELECT auth_user_id,now()-interval '10 days',NULL FROM rewards.players;
INSERT INTO rewards.wallets(player_id) SELECT id FROM rewards.players;
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at)
SELECT id,auth_user_id,CASE right(id::text,1) WHEN '1' THEN 'alpha' WHEN '2' THEN 'beta' ELSE 'gamma' END,now()-interval '10 days',now()-interval '10 days' FROM rewards.players;
INSERT INTO rewards.scoring_rules VALUES ('00000000-0000-4000-8000-000000000021','daily_activity',true);
INSERT INTO rewards.scoring_rule_versions VALUES('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000021',10,'daily',NULL,'{}',now()-interval '10 days',NULL,10,70,310);
INSERT INTO rewards.persian_calendar VALUES('1405-09-01',(now() AT TIME ZONE 'Asia/Tehran')::date-10),('1405-09-10',(now() AT TIME ZONE 'Asia/Tehran')::date-2),('1405-10-01',(now() AT TIME ZONE 'Asia/Tehran')::date+20);
INSERT INTO rewards.trusted_report_sources VALUES(123,456,true);
INSERT INTO public.plato_id_scanner_uploads(id,operator_id) VALUES
 ('00000000-0000-4000-8000-000000000031','00000000-0000-4000-8000-000000000011'),
 ('00000000-0000-4000-8000-000000000032','00000000-0000-4000-8000-000000000011'),
 ('00000000-0000-4000-8000-000000000033','00000000-0000-4000-8000-000000000011'),
 ('00000000-0000-4000-8000-000000000034','00000000-0000-4000-8000-000000000011');
UPDATE public.plato_id_scanner_uploads SET status='uploaded',ocr_result='{}' WHERE id='00000000-0000-4000-8000-000000000034';

-- New identity on this Tehran day, not at midnight. Prove removal of full-day restriction.
UPDATE rewards.identity_links SET valid_from=clock_timestamp()-interval '1 second',verified_at=clock_timestamp()-interval '1 second' WHERE normalized_id='alpha';
INSERT INTO rewards.persian_calendar VALUES('1405-09-12',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date),('1405-09-13',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date+1);
\ir ../../supabase/migrations/20261221050000_rewards_independent_activity.sql
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000041','00000000-0000-4000-8000-000000000031',1,'00000000-0000-4000-8000-000000000011','approved','["@Alpha","ALPHA","unknown"]');
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM rewards.point_transactions)<>0 OR NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE status='pending') THEN RAISE EXCEPTION 'expected current-day pending test'; END IF; END $$;
\ir ../../supabase/migrations/20261221100000_rewards_instant_activity.sql
SET ROLE rewards_report_worker;
SELECT rewards_scheduler.run_due_scanner_activity();
RESET ROLE;
DO $$ BEGIN
 IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000001')<>10 OR (SELECT count(*) FROM rewards.point_transactions)<>1 OR NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000041' AND status='processed' AND result->>'awarded'='10') THEN RAISE EXCEPTION 'current day pending not credited without full-day identity: %',(SELECT jsonb_agg(to_jsonb(r)) FROM rewards.scanner_activity_receipts r); END IF;
END $$;
-- Actual scanner AFTER INSERT trigger should finish before approval returns, with no scheduler run.
SET ROLE authenticated;
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000042','00000000-0000-4000-8000-000000000032',1,'00000000-0000-4000-8000-000000000011','approved','["beta","alpha","unknown"]');
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>2 OR (SELECT sum(available) FROM rewards.wallets)<>20 OR NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000042' AND status='processed' AND result->>'awarded'='10' AND result->>'duplicate'='1') THEN RAISE EXCEPTION 'scanner not synchronous or duplicate: %',(SELECT jsonb_agg(to_jsonb(r)) FROM rewards.scanner_activity_receipts r); END IF;
END $$;
-- Corrected already-credited review and fake/non-OCR upload are manual review only.
SET ROLE authenticated;
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000043','00000000-0000-4000-8000-000000000032',2,'00000000-0000-4000-8000-000000000011','approved','["gamma"]'),
 ('00000000-0000-4000-8000-000000000045','00000000-0000-4000-8000-000000000034',1,'00000000-0000-4000-8000-000000000011','approved','["gamma"]');
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM rewards.point_transactions)<>2 OR (SELECT count(*) FROM rewards.scanner_activity_receipts WHERE status='review')<>2 THEN RAISE EXCEPTION 'invalid or revised scanner auto-award'; END IF; END $$;
-- Independent Telegram report, current day, reward Gamma immediately, Alpha already credited.
INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id) VALUES('1405-09-12',2,ARRAY['alpha','gamma'],123,456,1);
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>3 OR (SELECT sum(available) FROM rewards.wallets)<>30 OR EXISTS(SELECT 1 FROM rewards.wallets WHERE available<>10) OR NOT EXISTS(SELECT 1 FROM rewards.report_job_runs WHERE status='processed' AND result->>'awarded'='10') THEN RAISE EXCEPTION 'telegram not synchronous or duplicates: %',(SELECT jsonb_agg(to_jsonb(r)) FROM rewards.report_job_runs r); END IF;
END $$;
-- Manual scanner forward, independently verified source, already rewarded beta: no duplicate.
CREATE OR REPLACE FUNCTION rewards.scanner_forward_archive(uuid) RETURNS TABLE(archive_date text,source_bot_id bigint,plato_ids text[]) LANGUAGE sql AS $$ SELECT '1405-09-12'::text,123::bigint,ARRAY['beta']::text[] $$;
INSERT INTO public.plato_id_scanner_telegram_deliveries VALUES('00000000-0000-4000-8000-000000000051','00000000-0000-4000-8000-000000000052',clock_timestamp());
DO $$ BEGIN IF public.rewards_import_scanner_forward('00000000-0000-4000-8000-000000000052','1405-09-12',1,123,456,2)<>'accepted' THEN RAISE EXCEPTION 'manual forward failed'; END IF; IF (SELECT count(*) FROM rewards.point_transactions)<>3 THEN RAISE EXCEPTION 'forward duplicated'; END IF; END $$;
-- A new account cannot collect the same Plato ID after transfer within the activity day.
INSERT INTO rewards.players VALUES ('00000000-0000-4000-8000-000000000004','active','00000000-0000-4000-8000-000000000014');
INSERT INTO rewards.auth_account_projection VALUES('00000000-0000-4000-8000-000000000014',clock_timestamp()-interval '1 minute',NULL);
INSERT INTO rewards.wallets(player_id) VALUES('00000000-0000-4000-8000-000000000004');
UPDATE rewards.identity_links SET valid_until=clock_timestamp() WHERE normalized_id='alpha' AND valid_until IS NULL;
INSERT INTO rewards.identity_links(player_id,auth_user_id,normalized_id,valid_from,verified_at) VALUES('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000014','alpha',clock_timestamp(),clock_timestamp());
SET ROLE authenticated;
INSERT INTO public.plato_id_scanner_review_revisions VALUES ('00000000-0000-4000-8000-000000000046','00000000-0000-4000-8000-000000000033',1,'00000000-0000-4000-8000-000000000011','approved','["alpha","beta"]');
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM rewards.point_transactions)<>3 OR (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000004')<>0 THEN RAISE EXCEPTION 'transferred identity paid twice'; END IF; END $$;
-- Unauthorized and future Telegram reports never award. A paused club never awards or accepts scanner evidence.
INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id) VALUES('1405-09-12',1,ARRAY['alpha'],123,999,3),('1405-09-13',1,ARRAY['alpha'],123,456,4);
UPDATE rewards.system_settings SET mode='paused';
SET ROLE rewards_report_worker;
SELECT rewards_scheduler.run_due_scanner_activity();
SELECT rewards_scheduler.run_new_telegram_activity();
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>3 OR (SELECT sum(available) FROM rewards.wallets)<>30 THEN RAISE EXCEPTION 'unauthorized or future award'; END IF;
 IF has_function_privilege('authenticated','rewards_scheduler.instant_scanner_receipt()','EXECUTE') OR has_function_privilege('service_role','rewards_scheduler.instant_telegram_receipt()','EXECUTE') OR has_function_privilege('authenticated','rewards.instant_evidence_time(date,text)','EXECUTE') OR has_function_privilege('anon','rewards_scheduler.process_scanner_receipt(uuid)','EXECUTE') THEN RAISE EXCEPTION 'internal function privilege leak'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.report_job_runs WHERE status='failed') THEN RAISE EXCEPTION 'untrusted source not rejected'; END IF;
END $$;
SELECT 'CM112 immediate Scanner and Telegram, pending current-day, cross-source dedup, revised evidence, transfer, trust, future date, pause, ACL PASS' AS result;
