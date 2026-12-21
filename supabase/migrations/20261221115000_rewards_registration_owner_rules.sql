BEGIN;
-- CM113-R05: first source-specific adapter and prospectively versioned owner controls.
-- All new rules start disabled. No historical registrations are scanned or awarded.
CREATE TABLE rewards.cm113_registration_receipts(
 registration_id uuid PRIMARY KEY REFERENCES public.registrations(id),
 tournament_id uuid NOT NULL,
 auth_user_id uuid NOT NULL,
 normalized_id text NOT NULL,
 title text NOT NULL,
 occurred_at timestamptz NOT NULL,
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','credited','review','retry')),
 event_id uuid REFERENCES rewards.activity_events(id),
 last_error text,
 UNIQUE(tournament_id,auth_user_id)
);
ALTER TABLE rewards.cm113_registration_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.cm113_registration_receipts FROM PUBLIC,anon,authenticated,service_role;
-- Rule defaults are approved values; disabled until explicit owner enable and gated release.
INSERT INTO rewards.scoring_rules(rule_key,enabled) VALUES
 ('profile_photo',false),('tournament_registration',false),('tournament_no_show',false),('tournament_withdrawal',false)
 ON CONFLICT(rule_key) DO NOTHING;
INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,conditions,effective_from)
SELECT r.id,1,CASE r.rule_key WHEN 'profile_photo' THEN 20 WHEN 'tournament_registration' THEN 10 WHEN 'tournament_no_show' THEN 20 ELSE 50 END,
 CASE WHEN r.rule_key='profile_photo' THEN 'once' ELSE 'event' END,'{}'::jsonb,clock_timestamp()
FROM rewards.scoring_rules r WHERE r.rule_key IN ('profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal')
 AND NOT EXISTS(SELECT 1 FROM rewards.scoring_rule_versions v WHERE v.rule_id=r.id);

CREATE FUNCTION private.cm113_assert_owner() RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=auth.uid();
BEGIN
 IF actor IS NULL OR private.has_role(ARRAY['owner']) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
 PERFORM rewards.require_manager_permission(actor,'rules.manage');
 IF NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection a WHERE a.id=actor AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())) THEN
  RAISE EXCEPTION 'Active confirmed owner required' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_assert_owner() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_configure_rule(p_key text,p_points bigint,p_enabled boolean,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner(); r rewards.scoring_rules%ROWTYPE; v rewards.scoring_rule_versions%ROWTYPE; changed_at timestamptz; next_ver integer;
BEGIN
 IF p_key NOT IN ('profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal') OR p_key IS NULL OR p_points IS NULL OR p_points<0 OR p_points>9007199254740991 OR p_enabled IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500 THEN RAISE EXCEPTION 'Invalid rule configuration' USING ERRCODE='22023'; END IF;
 -- Other adapters are not ready; require verified integration before enabling.
 IF p_enabled AND p_key NOT IN ('tournament_registration','profile_photo') THEN RAISE EXCEPTION 'Rule source adapter not ready' USING ERRCODE='55000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.system.mode',0));
 SELECT * INTO STRICT r FROM rewards.scoring_rules WHERE rule_key=p_key FOR UPDATE;
 changed_at:=clock_timestamp();
 IF EXISTS(SELECT 1 FROM rewards.scoring_rule_versions WHERE rule_id=r.id AND effective_from>changed_at) THEN RAISE EXCEPTION 'Future rule version exists' USING ERRCODE='55000'; END IF;
 SELECT * INTO STRICT v FROM rewards.scoring_rule_versions WHERE rule_id=r.id AND effective_until IS NULL FOR UPDATE;
 IF v.points IS DISTINCT FROM p_points THEN
  IF changed_at<=v.effective_from THEN RAISE EXCEPTION 'Invalid version boundary'; END IF;
  SELECT max(version)+1 INTO next_ver FROM rewards.scoring_rule_versions WHERE rule_id=r.id;
  UPDATE rewards.scoring_rule_versions SET effective_until=changed_at WHERE id=v.id;
  INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,conditions,effective_from)
   VALUES(r.id,next_ver,p_points,v.frequency,'{}'::jsonb,changed_at);
 END IF;
 UPDATE rewards.scoring_rules SET enabled=p_enabled WHERE id=r.id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
 VALUES(actor,'cm113.rule.configure','scoring_rule',r.id,btrim(p_reason),jsonb_build_object('before_points',v.points,'after_points',p_points,'before_enabled',r.enabled,'after_enabled',p_enabled,'effective_from',changed_at));
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_configure_rule(text,bigint,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_configure_rule(text,bigint,boolean,text) TO authenticated;
CREATE FUNCTION public.rewards_cm113_configure_rule(p_key text,p_points bigint,p_enabled boolean,p_reason text) RETURNS void
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT private.cm113_configure_rule(p_key,p_points,p_enabled,p_reason); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_configure_rule(text,bigint,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_configure_rule(text,bigint,boolean,text) TO authenticated;

CREATE FUNCTION private.cm113_process_registration(p_registration uuid) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE receipt rewards.cm113_registration_receipts%ROWTYPE; member_id uuid; member_count bigint; eid uuid; result text;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RETURN 'inactive'; END IF;
 SELECT * INTO STRICT receipt FROM rewards.cm113_registration_receipts WHERE registration_id=p_registration FOR UPDATE;
 IF receipt.state='credited' THEN RETURN 'credited'; END IF;
 SELECT count(*) INTO member_count
 FROM rewards.players p JOIN rewards.identity_links l ON l.player_id=p.id AND l.auth_user_id=p.auth_user_id
 JOIN rewards.auth_account_projection a ON a.id=p.auth_user_id AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
 WHERE p.auth_user_id=receipt.auth_user_id AND p.status='active' AND l.normalized_id=receipt.normalized_id AND l.valid_from<=receipt.occurred_at AND l.verified_at<=receipt.occurred_at AND (l.valid_until IS NULL OR l.valid_until>receipt.occurred_at);
 IF member_count<>1 THEN UPDATE rewards.cm113_registration_receipts SET state='review',last_error='identity_at_event_unresolved' WHERE registration_id=p_registration; RETURN 'review'; END IF;
 SELECT p.id INTO STRICT member_id FROM rewards.players p JOIN rewards.identity_links l ON l.player_id=p.id AND l.auth_user_id=p.auth_user_id
 WHERE p.auth_user_id=receipt.auth_user_id AND p.status='active' AND l.normalized_id=receipt.normalized_id AND l.valid_from<=receipt.occurred_at AND l.verified_at<=receipt.occurred_at AND (l.valid_until IS NULL OR l.valid_until>receipt.occurred_at);
 BEGIN
  INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,source_ref,status)
   VALUES(member_id,'tournament_registration',receipt.tournament_id::text,receipt.occurred_at,'registration:'||receipt.registration_id,'eligible')
   ON CONFLICT(player_id,event_type,event_key) DO NOTHING RETURNING id INTO eid;
  IF eid IS NULL THEN
   SELECT id INTO STRICT eid FROM rewards.activity_events WHERE player_id=member_id AND event_type='tournament_registration' AND event_key=receipt.tournament_id::text AND source_ref='registration:'||receipt.registration_id;
  END IF;
  INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title) VALUES(eid,member_id,left(receipt.title,200)) ON CONFLICT(event_id) DO NOTHING;
  SELECT outcome INTO result FROM rewards.cm113_score_trusted_event(eid);
  IF result IN ('applied','duplicate') THEN UPDATE rewards.cm113_registration_receipts SET state='credited',event_id=eid,last_error=NULL WHERE registration_id=p_registration; RETURN 'credited'; END IF;
  UPDATE rewards.cm113_registration_receipts SET state='retry',event_id=eid,last_error=result WHERE registration_id=p_registration; RETURN 'retry';
 EXCEPTION WHEN OTHERS THEN
  -- Keep immutable source receipt, while not blocking the approved registration.
  UPDATE rewards.cm113_registration_receipts SET state='retry',last_error=SQLSTATE WHERE registration_id=p_registration;
  RETURN 'retry';
 END;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_process_registration(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_registration_confirmed() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE title_now text; event_at timestamptz;
BEGIN
 IF OLD.status IS DISTINCT FROM 'pending' OR NEW.status IS DISTINCT FROM 'approved' OR NEW.is_reserve IS DISTINCT FROM false
 OR NEW.registration_type IS DISTINCT FROM 'individual' OR NEW.slot_count IS DISTINCT FROM 1 THEN RETURN NEW; END IF;
 -- The actual BEFORE guard enforces manager authorization, roster, timing, eligibility and reserve order.
 SELECT t.title INTO title_now FROM public.tournaments t JOIN private.p02_registration_config c ON c.tournament_id=t.id
 WHERE t.id=NEW.tournament_id AND c.rules->>'capacity_unit'='players' AND t.status='published';
 IF NOT FOUND THEN RETURN NEW; END IF;
 IF NOT rewards.report_mode_is_active() OR NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE rule_key='tournament_registration' AND enabled) THEN RETURN NEW; END IF;
 event_at:=clock_timestamp();
 INSERT INTO rewards.cm113_registration_receipts(registration_id,tournament_id,auth_user_id,normalized_id,title,occurred_at)
 VALUES(NEW.id,NEW.tournament_id,NEW.player_id,lower(btrim(NEW.plato_id)),left(coalesce(nullif(btrim(title_now),''),'مسابقه'),200),event_at)
 ON CONFLICT DO NOTHING;
 IF FOUND THEN PERFORM private.cm113_process_registration(NEW.id); END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_registration_confirmed() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER cm113_registration_confirmed AFTER UPDATE OF status,is_reserve ON public.registrations
 FOR EACH ROW EXECUTE FUNCTION private.cm113_registration_confirmed();

CREATE FUNCTION private.cm113_registration_queue(p_retry boolean) RETURNS TABLE(state text,total bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner(); r record;
BEGIN
 IF p_retry IS NULL THEN RAISE EXCEPTION 'Invalid retry selection'; END IF;
 IF p_retry THEN
   FOR r IN SELECT q.registration_id FROM rewards.cm113_registration_receipts q WHERE q.state IN ('pending','retry','review') ORDER BY q.occurred_at LIMIT 50 LOOP
     PERFORM private.cm113_process_registration(r.registration_id);
   END LOOP;
   INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(actor,'cm113.registration.retry','registration_receipt','Owner retry pending registration awards','{}'::jsonb);
 END IF;
 RETURN QUERY SELECT q.state,count(*)::bigint FROM rewards.cm113_registration_receipts q GROUP BY q.state ORDER BY q.state;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_registration_queue(boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_registration_queue(boolean) TO authenticated;
CREATE FUNCTION public.rewards_cm113_registration_queue(p_retry boolean DEFAULT false) RETURNS TABLE(state text,total bigint)
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT * FROM private.cm113_registration_queue(p_retry); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_registration_queue(boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_registration_queue(boolean) TO authenticated;
CREATE OR REPLACE FUNCTION public.rewards_set_scoring_rule_enabled(p_rule_id uuid, p_enabled boolean, p_reason text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; current_enabled boolean;
BEGIN
  PERFORM rewards.require_manager_permission(actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing scoring rules' USING ERRCODE='55000'; END IF;
  IF p_rule_id IS NULL OR p_enabled IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500 THEN RAISE EXCEPTION 'Invalid rule toggle' USING ERRCODE='22023'; END IF;
  IF NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE id=p_rule_id AND rule_key='daily_activity') THEN RAISE EXCEPTION 'Use the owner CM113 control for this rule' USING ERRCODE='42501'; END IF;
  SELECT enabled INTO STRICT current_enabled FROM rewards.scoring_rules WHERE id=p_rule_id FOR UPDATE;
  IF p_enabled AND NOT EXISTS(SELECT 1 FROM rewards.scoring_rule_versions v WHERE v.rule_id=p_rule_id AND v.frequency='daily'
    AND v.points>0 AND v.daily_cap>0 AND v.weekly_cap>0 AND v.monthly_cap>0 AND v.conditions='{}'::jsonb)
  THEN RAISE EXCEPTION 'Rule has no valid scoring version' USING ERRCODE='22023'; END IF;
  UPDATE rewards.scoring_rules SET enabled=p_enabled WHERE id=p_rule_id;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(actor,'rule.enabled','scoring_rule',p_rule_id,btrim(p_reason),jsonb_build_object('before',current_enabled,'after',p_enabled));
  RETURN p_enabled;
END $function$

;
COMMIT;
