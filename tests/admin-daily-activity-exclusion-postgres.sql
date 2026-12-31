\set ON_ERROR_STOP on
CREATE ROLE rewards_report_worker NOLOGIN;
CREATE ROLE rewards_late_approver NOLOGIN;
CREATE ROLE rewards_api_writer NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;
CREATE SCHEMA rewards; CREATE SCHEMA rewards_scheduler;
CREATE TABLE rewards.admin_challenge_admins(player_id uuid PRIMARY KEY,enabled boolean);
ALTER TABLE rewards.admin_challenge_admins ENABLE ROW LEVEL SECURITY;
CREATE TABLE rewards.players(id uuid PRIMARY KEY,status text);
CREATE TABLE rewards.wallets(player_id uuid PRIMARY KEY,available bigint);
CREATE TABLE rewards.auth_account_projection(id uuid PRIMARY KEY,banned_until timestamptz,created_at timestamptz);
CREATE TABLE rewards.identity_links(player_id uuid,auth_user_id uuid,normalized_id text,valid_from timestamptz,valid_until timestamptz,verified_at timestamptz);
CREATE TABLE rewards.daily_identity_claims(normalized_id text,activity_date date,player_id uuid);
CREATE TABLE rewards.activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid,event_type text,event_key text,activity_date date,source_ref text,status text,UNIQUE(player_id,event_type,event_key));
CREATE TABLE rewards.point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid,event_id uuid,rule_version_id uuid,operation_key text UNIQUE,delta_earned bigint,delta_available bigint,delta_reserved bigint,delta_spent bigint);
CREATE TABLE rewards.scoring_rules(id uuid PRIMARY KEY,rule_key text,enabled boolean);
CREATE TABLE rewards.scoring_rule_versions(id uuid PRIMARY KEY,rule_id uuid,frequency text,conditions jsonb,effective_from timestamptz,effective_until timestamptz,points bigint);
CREATE TABLE rewards.system_settings(id integer PRIMARY KEY,mode text);
CREATE TABLE rewards.late_event_reviews(event_id uuid PRIMARY KEY,reason text,rejected_at timestamptz,approved_at timestamptz,approved_by uuid,approval_reason text,awarded_points bigint);
CREATE TABLE rewards.scanner_activity_receipts(review_id uuid PRIMARY KEY,received_at timestamptz,activity_date date,normalized_ids text[],status text,attempts integer,last_run_at timestamptz,result jsonb,error_state text,explicit_activity_date boolean);
CREATE TABLE rewards.daily_review_queue(report_id uuid,normalized_id text,activity_date date,status text);
CREATE TABLE rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
CREATE TABLE public.plato_land_active_ids_reports(id uuid PRIMARY KEY,archive_date text,plato_ids text[]);
CREATE FUNCTION rewards.instant_evidence_time(date,text) RETURNS timestamptz LANGUAGE sql STABLE AS $$SELECT NULL::timestamptz$$;
CREATE FUNCTION rewards.claim_daily_identity(text,date,uuid) RETURNS void LANGUAGE sql AS $$INSERT INTO rewards.daily_identity_claims VALUES(lower(btrim($1)),$2,$3)$$;
CREATE FUNCTION rewards.guard_late_daily(uuid,date) RETURNS void LANGUAGE sql AS $$SELECT NULL::void$$;
CREATE FUNCTION rewards.require_manager_permission(uuid,text) RETURNS void LANGUAGE sql AS $$SELECT NULL::void$$;
CREATE FUNCTION rewards.validate_report_source(uuid) RETURNS void LANGUAGE sql AS $$SELECT NULL::void$$;
CREATE FUNCTION rewards.resolve_archive_date(text) RETURNS date LANGUAGE sql AS $$SELECT $1::date$$;
CREATE FUNCTION rewards.resolve_daily_review(uuid,text,date,uuid,text,text) RETURNS void LANGUAGE sql AS $$SELECT NULL::void$$;
CREATE FUNCTION rewards.report_mode_is_active() RETURNS boolean LANGUAGE sql AS $$SELECT true$$;
CREATE FUNCTION rewards.limit_daily_award(uuid,uuid,date) RETURNS bigint LANGUAGE sql AS $$SELECT 10::bigint$$;
CREATE FUNCTION rewards.post_delta(uuid,text,bigint,bigint,bigint,bigint,text,uuid,uuid,uuid) RETURNS uuid LANGUAGE plpgsql AS $$DECLARE t uuid; BEGIN INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,event_id,rule_version_id) VALUES($1,$2,$3,$4,$5,$6,$9,$10) RETURNING id INTO t; UPDATE rewards.wallets SET available=available+$4 WHERE player_id=$1; RETURN t; END$$;
CREATE FUNCTION public.assert_daily(b boolean,m text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF b IS DISTINCT FROM true THEN RAISE EXCEPTION 'Assertion failed: %',m; END IF; END$$;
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
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND ((instant_at IS NULL AND ((p_day<DATE '2026-12-26' AND l.valid_from<=a AND l.verified_at<=a AND u.created_at<=a) OR (p_day>=DATE '2026-12-26' AND l.valid_from<b AND l.verified_at<b AND u.created_at<b)) AND (l.valid_until IS NULL OR l.valid_until>=b)) OR (instant_at IS NOT NULL AND l.valid_from<=instant_at AND (l.valid_until IS NULL OR l.valid_until>instant_at) AND l.verified_at<=instant_at AND u.created_at<=instant_at)) AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
-- A transferred ID cannot credit a second player on the same day. Preserve the first claim.
IF EXISTS(SELECT 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id<>p) THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $function$;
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
CREATE OR REPLACE FUNCTION rewards.approve_late_candidate(p_event uuid, p_actor uuid, p_reason text)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE e rewards.activity_events%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; n bigint; a timestamptz; b timestamptz;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_reason IS NULL OR btrim(p_reason)='' THEN RAISE EXCEPTION 'Reason required'; END IF;
PERFORM 1 FROM rewards.system_settings WHERE id=1 AND mode='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Club not active'; END IF;
SELECT * INTO STRICT e FROM rewards.activity_events WHERE id=p_event AND event_type='daily_activity' AND status='eligible' FOR SHARE;
PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Inactive player'; END IF;
PERFORM 1 FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Missing wallet'; END IF;
PERFORM 1 FROM rewards.late_event_reviews WHERE event_id=e.id AND rejected_at IS NULL AND approved_at IS NULL FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Review unavailable'; END IF;
IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key='daily-award:'||e.id OR (event_id=e.id AND delta_earned>0)) THEN RAISE EXCEPTION 'Already finalized'; END IF;
a:=e.activity_date::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(e.activity_date+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>clock_timestamp() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
SELECT rv.* INTO STRICT v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.enabled AND r.rule_key='daily_activity' AND rv.effective_from<=a AND (rv.effective_until IS NULL OR rv.effective_until>=b) FOR SHARE OF rv,r;
IF v.frequency<>'daily' OR v.conditions<>'{}'::jsonb THEN RAISE EXCEPTION 'Rule requires review'; END IF;
n:=rewards.limit_daily_award(e.player_id,v.id,e.activity_date);
PERFORM rewards.post_delta(e.player_id,'daily-award:'||e.id,n,n,0,0,'Late activity approval',p_actor,e.id,v.id);
UPDATE rewards.late_event_reviews SET approved_at=clock_timestamp(),approved_by=p_actor,approval_reason=btrim(p_reason),awarded_points=n WHERE event_id=e.id;
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'late.approve','activity_event',e.id,btrim(p_reason),jsonb_build_object('points',n));
RETURN n;
END $function$;
CREATE OR REPLACE FUNCTION rewards.approve_review_event(p_report uuid, p_id text, p_day date, p_actor uuid, p_player uuid, p_evidence text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE a timestamptz; b timestamptz; e uuid;
BEGIN
PERFORM rewards.require_manager_permission(p_actor,'activity.review');
IF p_evidence IS NULL OR btrim(p_evidence)='' OR p_day IS NULL THEN RAISE EXCEPTION 'Evidence required'; END IF;
PERFORM rewards.validate_report_source(p_report);
IF p_day IS DISTINCT FROM (SELECT rewards.resolve_archive_date(archive_date) FROM public.plato_land_active_ids_reports WHERE id=p_report) THEN RAISE EXCEPTION 'Date mismatch'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RAISE EXCEPTION 'Day incomplete'; END IF;
PERFORM 1 FROM rewards.daily_review_queue WHERE report_id=p_report AND normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND status='pending' FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Pending review missing'; END IF;
PERFORM 1 FROM public.plato_land_active_ids_reports r WHERE r.id=p_report AND EXISTS(SELECT 1 FROM unnest(r.plato_ids) x WHERE lower(btrim(x))=lower(btrim(p_id))) FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Source missing'; END IF;
LOCK TABLE rewards.identity_links IN SHARE MODE;
PERFORM 1 FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.player_id=p_player AND l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a) AND l.verified_at<b AND u.created_at<b AND m.status='active';
IF NOT FOUND THEN RAISE EXCEPTION 'Historical ownership missing'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p_player);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p_player,'daily_activity',p_day::text,p_day,p_report::text,'eligible') ON CONFLICT DO NOTHING RETURNING id INTO e;
IF e IS NULL THEN SELECT id INTO e FROM rewards.activity_events WHERE player_id=p_player AND event_type='daily_activity' AND activity_date=p_day AND status='eligible'; END IF;
IF e IS NULL THEN RAISE EXCEPTION 'Existing event requires review'; END IF;
PERFORM rewards.resolve_daily_review(p_report,p_id,p_day,p_actor,'resolved',p_evidence);
INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(p_actor,'daily_review_event','activity_event',e,p_evidence,jsonb_build_object('report',p_report,'player',p_player));
RETURN e;
END; $function$;
CREATE OR REPLACE FUNCTION rewards_scheduler.process_scanner_receipt(p_review uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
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
END $function$;
GRANT USAGE ON SCHEMA rewards,rewards_scheduler TO rewards_report_worker,rewards_late_approver,rewards_api_writer,authenticated,anon;
GRANT SELECT,INSERT,UPDATE ON ALL TABLES IN SCHEMA rewards TO rewards_report_worker,rewards_late_approver,rewards_api_writer;
REVOKE ALL ON rewards.admin_challenge_admins FROM rewards_report_worker,rewards_late_approver,rewards_api_writer;
-- roles are intentionally denied direct roster access
INSERT INTO rewards.players SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'active' FROM generate_series(1,13) i;
INSERT INTO rewards.wallets SELECT id,0 FROM rewards.players;
INSERT INTO rewards.auth_account_projection SELECT id,NULL,now()-interval '30 days' FROM rewards.players;
INSERT INTO rewards.identity_links SELECT id,id,'member'||row_number() OVER(ORDER BY id),now()-interval '30 days',NULL,now()-interval '30 days' FROM rewards.players;
INSERT INTO rewards.admin_challenge_admins SELECT id,id::text NOT LIKE '%000000000011' FROM rewards.players ORDER BY id LIMIT 11;
INSERT INTO rewards.system_settings VALUES(1,'active');
INSERT INTO rewards.scoring_rules VALUES('00000000-0000-0000-0001-000000000001','daily_activity',true);
INSERT INTO rewards.scoring_rule_versions VALUES('00000000-0000-0000-0001-000000000002','00000000-0000-0000-0001-000000000001','daily','{}',now()-interval '30 days',NULL,10);
-- existing historical award must survive
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES('00000000-0000-0000-0000-000000000001','daily_activity','historical',current_date-6,'historical','eligible');
INSERT INTO rewards.point_transactions(player_id,event_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent) SELECT player_id,id,'daily-award:'||id,10,10,0,0 FROM rewards.activity_events WHERE event_key='historical';
UPDATE rewards.wallets SET available=10 WHERE player_id='00000000-0000-0000-0000-000000000001';
\ir ../supabase/migrations/20261231140000_admin_daily_activity_exclusion.sql
SELECT public.assert_daily((SELECT count(*)=11 FROM rewards.admin_challenge_admins WHERE rewards.daily_activity_admin_excluded(player_id)),'all 11 including disabled');
SELECT public.assert_daily(NOT has_table_privilege('rewards_report_worker','rewards.admin_challenge_admins','SELECT'),'roster remains private');
SELECT public.assert_daily(NOT has_function_privilege('anon','rewards.daily_activity_admin_excluded(uuid)','EXECUTE') AND NOT has_function_privilege('authenticated','rewards.daily_activity_admin_excluded(uuid)','EXECUTE'),'public helper denied');
SET ROLE rewards_report_worker;
SELECT public.assert_daily((SELECT bool_and(rewards.ingest_daily_candidate('member'||i,current_date-2,'test')='excluded_admin') FROM generate_series(1,11) i),'all eleven skip ingestion');
SELECT public.assert_daily(rewards.ingest_daily_candidate('member12',current_date-2,'test')='eligible','normal member eligible');
RESET ROLE;
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES('00000000-0000-0000-0000-000000000001','daily_activity','pending',current_date-2,'pending','eligible');
SET ROLE rewards_report_worker;
SELECT public.assert_daily(rewards.award_daily_candidate((SELECT id FROM rewards.activity_events WHERE event_key='pending'))=0,'previously pending admin no credit');
SELECT public.assert_daily(rewards.award_daily_candidate((SELECT id FROM rewards.activity_events WHERE player_id='00000000-0000-0000-0000-000000000012'))=10,'normal member paid');
RESET ROLE;
SET ROLE rewards_late_approver;
DO $$BEGIN PERFORM rewards.approve_late_candidate((SELECT id FROM rewards.activity_events WHERE event_key='pending'),NULL,'fixture'); RAISE EXCEPTION 'late guard missing'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Admin excluded from daily activity' THEN RAISE; END IF; END$$;
RESET ROLE;
-- Direct ledger denial even from another writer, unrelated points unchanged.
SET ROLE rewards_api_writer;
DO $$BEGIN INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available) VALUES('00000000-0000-0000-0000-000000000001','daily-award:fixture',10,10); RAISE EXCEPTION 'ledger guard missing'; EXCEPTION WHEN check_violation THEN NULL; END$$;
INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available) VALUES('00000000-0000-0000-0000-000000000001','challenge:fixture',5,5);
RESET ROLE;
INSERT INTO rewards.scanner_activity_receipts VALUES('00000000-0000-0000-0001-000000000003',now()-interval '1 day',current_date-2,ARRAY['member1','member13'],'pending',0,NULL,NULL,NULL,true);
SET ROLE rewards_report_worker;
SELECT public.assert_daily(rewards_scheduler.process_scanner_receipt('00000000-0000-0000-0001-000000000003'),'mixed scanner receipt processes');
RESET ROLE;
SELECT public.assert_daily((SELECT result->>'excluded_admin'='1' AND result->>'awarded'='10' FROM rewards.scanner_activity_receipts),'scanner skip admin, preserve member award');
SELECT public.assert_daily((SELECT count(*)=1 FROM rewards.point_transactions WHERE operation_key LIKE 'daily-award:%' AND player_id='00000000-0000-0000-0000-000000000001'),'historical admin credit remains, no new');
INSERT INTO rewards.admin_challenge_admins VALUES('00000000-0000-0000-0000-000000000013',true);
SELECT public.assert_daily(rewards.daily_activity_admin_excluded('00000000-0000-0000-0000-000000000013'),'future admin automatically excluded');
\ir ../ops/rewards/admin-daily-activity-exclusion-rollback.sql
SELECT public.assert_daily(to_regprocedure('rewards.daily_activity_admin_excluded(uuid)') IS NULL,'rollback removes helper');
SELECT 'ADMIN_DAILY_ACTIVITY_EXCLUSION_DB_PASS';
