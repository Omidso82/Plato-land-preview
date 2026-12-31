begin;
-- Exact production baseline; fail closed if any function changed concurrently.
DO $$ BEGIN
IF md5(pg_get_functiondef('rewards.approve_late_candidate(uuid,uuid,text)'::regprocedure)) IS DISTINCT FROM '69ef5f9043e6dfdc0918671f644feca2' THEN RAISE EXCEPTION 'Unexpected baseline: approve_late_candidate'; END IF;
IF md5(pg_get_functiondef('rewards.approve_review_event(uuid,text,date,uuid,uuid,text)'::regprocedure)) IS DISTINCT FROM 'e7a62fd9da743a589947ec2e324c0008' THEN RAISE EXCEPTION 'Unexpected baseline: approve_review_event'; END IF;
IF md5(pg_get_functiondef('rewards.award_daily_candidate(uuid)'::regprocedure)) IS DISTINCT FROM 'ea624653585b54df81e02982dda7db9f' THEN RAISE EXCEPTION 'Unexpected baseline: award_daily_candidate'; END IF;
IF md5(pg_get_functiondef('rewards.ingest_daily_candidate(text,date,text)'::regprocedure)) IS DISTINCT FROM 'd56292b97f7920b80a00a65552dee677' THEN RAISE EXCEPTION 'Unexpected baseline: ingest_daily_candidate'; END IF;
IF md5(pg_get_functiondef('rewards_scheduler.process_scanner_receipt(uuid)'::regprocedure)) IS DISTINCT FROM 'c0b3bd86c2b05341b384155a27277076' THEN RAISE EXCEPTION 'Unexpected baseline: process_scanner_receipt'; END IF;
END $$;
CREATE FUNCTION rewards.daily_activity_admin_excluded(p_player uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='pg_catalog' AS $$ SELECT EXISTS(SELECT 1 FROM rewards.admin_challenge_admins a WHERE a.player_id=p_player) $$;
REVOKE ALL ON FUNCTION rewards.daily_activity_admin_excluded(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION rewards.daily_activity_admin_excluded(uuid) TO rewards_report_worker,rewards_late_approver;
CREATE FUNCTION rewards.block_admin_daily_credit() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $guard$
BEGIN
 IF NEW.delta_earned>0 AND rewards.daily_activity_admin_excluded(NEW.player_id) AND (
  NEW.operation_key LIKE 'daily-award:%'
  OR EXISTS(SELECT 1 FROM rewards.activity_events e WHERE e.id=NEW.event_id AND e.player_id=NEW.player_id AND e.event_type='daily_activity')
  OR EXISTS(SELECT 1 FROM rewards.scoring_rule_versions v JOIN rewards.scoring_rules r ON r.id=v.rule_id WHERE v.id=NEW.rule_version_id AND r.rule_key='daily_activity')
 ) THEN RAISE EXCEPTION 'Admin excluded from daily activity' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $guard$;
REVOKE ALL ON FUNCTION rewards.block_admin_daily_credit() FROM PUBLIC;
CREATE TRIGGER block_admin_daily_credit BEFORE INSERT OR UPDATE OF player_id,event_id,rule_version_id,operation_key,delta_earned ON rewards.point_transactions FOR EACH ROW EXECUTE FUNCTION rewards.block_admin_daily_credit();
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
IF rewards.daily_activity_admin_excluded(p) THEN RETURN 'excluded_admin'; END IF;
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
IF rewards.daily_activity_admin_excluded(e.player_id) THEN RETURN 0; END IF;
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
IF rewards.daily_activity_admin_excluded(e.player_id) THEN RAISE EXCEPTION 'Admin excluded from daily activity'; END IF;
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
IF rewards.daily_activity_admin_excluded(p_player) THEN RAISE EXCEPTION 'Admin excluded from daily activity'; END IF;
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
 eligible integer:=0; duplicated integer:=0; excluded_admin integer:=0; unresolved integer:=0; awarded bigint:=0; err text;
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
     ELSIF outcome='excluded_admin' THEN excluded_admin:=excluded_admin+1;
     ELSE unresolved:=unresolved+1; END IF;
   END LOOP;
   FOR e IN SELECT id FROM rewards.activity_events WHERE source_ref='scanner:'||r.review_id::text
     AND event_type='daily_activity' AND activity_date=r.activity_date AND status='eligible' ORDER BY player_id,id
   LOOP awarded:=awarded+rewards.award_daily_candidate(e); END LOOP;
   UPDATE rewards.scanner_activity_receipts SET status='processed',attempts=attempts+1,last_run_at=clock_timestamp(),
     result=jsonb_build_object('eligible',eligible,'duplicate',duplicated,'review',unresolved,'excluded_admin',excluded_admin,'awarded',awarded),error_state=NULL WHERE review_id=r.review_id;
   RETURN true;
 EXCEPTION WHEN OTHERS THEN
   GET STACKED DIAGNOSTICS err=RETURNED_SQLSTATE;
   UPDATE rewards.scanner_activity_receipts SET status='failed',attempts=attempts+1,last_run_at=clock_timestamp(),error_state=err WHERE review_id=r.review_id;
   RETURN false;
 END;
END $function$;
commit;
