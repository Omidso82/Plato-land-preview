\set ON_ERROR_STOP on
\ir scoring-kernel.sql
-- Extend the previous isolated fixture with exact relevant production columns and a minimal trusted registration boundary.
CREATE SCHEMA auth; CREATE SCHEMA private;
GRANT USAGE ON SCHEMA auth,private TO authenticated;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $fn$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid; $fn$;
CREATE TABLE public.user_roles(user_id uuid,role text,PRIMARY KEY(user_id,role));
CREATE FUNCTION private.has_role(required_roles text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $fn$ SELECT EXISTS(SELECT 1 FROM public.user_roles WHERE user_id=auth.uid() AND role=ANY(required_roles)); $fn$;
CREATE FUNCTION rewards.current_actor() RETURNS uuid LANGUAGE sql STABLE AS $fn$ SELECT auth.uid(); $fn$;
CREATE TABLE rewards.manager_permissions(auth_user_id uuid,permission_key text,granted_at timestamptz NOT NULL DEFAULT now(),revoked_at timestamptz);
CREATE FUNCTION rewards.require_manager_permission(p_actor uuid,p_permission text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $fn$ BEGIN
 IF p_actor IS NULL OR p_actor IS DISTINCT FROM auth.uid() OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions WHERE auth_user_id=p_actor AND permission_key=p_permission AND revoked_at IS NULL AND granted_at<=clock_timestamp()) THEN RAISE EXCEPTION 'Permission denied' USING ERRCODE='42501'; END IF;
END $fn$;
CREATE TABLE rewards.audit_logs(id uuid DEFAULT gen_random_uuid(),actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
ALTER TABLE rewards.scoring_rules ALTER COLUMN id SET DEFAULT gen_random_uuid();
ALTER TABLE rewards.scoring_rule_versions ALTER COLUMN id SET DEFAULT gen_random_uuid();
ALTER TABLE rewards.scoring_rule_versions ADD COLUMN version integer;
WITH v AS(SELECT id,row_number() over(partition by rule_id order by effective_from) rn FROM rewards.scoring_rule_versions) UPDATE rewards.scoring_rule_versions s SET version=v.rn FROM v WHERE v.id=s.id;
ALTER TABLE rewards.scoring_rule_versions ALTER COLUMN version SET NOT NULL;
ALTER TABLE rewards.scoring_rule_versions ADD UNIQUE(rule_id,version);
CREATE TABLE public.tournaments(id uuid PRIMARY KEY,title text,status text);
CREATE TABLE private.p02_registration_config(tournament_id uuid PRIMARY KEY,rules jsonb);
CREATE TABLE public.registrations(id uuid PRIMARY KEY,tournament_id uuid NOT NULL,player_id uuid NOT NULL,status text NOT NULL,is_reserve boolean NOT NULL,registration_type text NOT NULL,slot_count integer NOT NULL,plato_id text NOT NULL);
ALTER TABLE public.registrations ENABLE ROW LEVEL SECURITY;
-- The production P02 guard was inspected read-only; this fixture exercises the AFTER adapter, not its unrelated roster rules.
INSERT INTO public.user_roles VALUES('00000000-0000-4000-8000-000000000011','owner');
INSERT INTO rewards.manager_permissions(auth_user_id,permission_key) VALUES('00000000-0000-4000-8000-000000000011','rules.manage'),('00000000-0000-4000-8000-000000000012','rules.manage');
UPDATE rewards.scoring_rules SET enabled=false WHERE rule_key<>'daily_activity';
\ir ../../supabase/migrations/20261221115000_rewards_registration_owner_rules.sql
DO $$BEGIN
 IF has_table_privilege('authenticated','rewards.cm113_registration_receipts','SELECT') OR has_function_privilege('authenticated','private.cm113_process_registration(uuid)','EXECUTE') OR has_function_privilege('anon','public.rewards_cm113_configure_rule(text,bigint,boolean,text)','EXECUTE') OR has_function_privilege('service_role','public.rewards_cm113_configure_rule(text,bigint,boolean,text)','EXECUTE') THEN RAISE EXCEPTION 'Registration source exposed'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm113_configure_rule('tournament_registration',10,true,'Delegated user'); RAISE EXCEPTION 'Delegate changed owner rules'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.rewards_cm113_registration_queue(true); RAISE EXCEPTION 'Delegate retried queue'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_configure_rule('tournament_registration',10,true,'Approved registration amount');
SELECT public.rewards_cm113_configure_rule('profile_photo',20,false,'Keep pending source disabled');
DO $$BEGIN
 BEGIN PERFORM public.rewards_cm113_configure_rule('tournament_no_show',20,true,'Premature activation'); RAISE EXCEPTION 'Unready source activated'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END$$;
RESET ROLE;
UPDATE rewards.system_settings SET mode='active' WHERE id=1;
INSERT INTO public.tournaments VALUES ('00000000-0000-4000-8000-000000000201','Synthetic Football','published'),('00000000-0000-4000-8000-000000000202','Synthetic Monster','published'),('00000000-0000-4000-8000-000000000203','Unmanaged','published'),('00000000-0000-4000-8000-000000000204','Synthetic Team','published'),('00000000-0000-4000-8000-000000000205','Future Event','published'),('00000000-0000-4000-8000-000000000206','Retry Event','published');
INSERT INTO private.p02_registration_config VALUES ('00000000-0000-4000-8000-000000000201','{"capacity_unit":"players"}'),('00000000-0000-4000-8000-000000000202','{"capacity_unit":"players"}'),('00000000-0000-4000-8000-000000000204','{"capacity_unit":"teams"}'),('00000000-0000-4000-8000-000000000205','{"capacity_unit":"players"}'),('00000000-0000-4000-8000-000000000206','{"capacity_unit":"players"}');
INSERT INTO public.registrations VALUES
 ('00000000-0000-4000-8000-000000000211','00000000-0000-4000-8000-000000000201','00000000-0000-4000-8000-000000000115','pending',false,'individual',1,'SYNTHETIC-CM113'),
 ('00000000-0000-4000-8000-000000000212','00000000-0000-4000-8000-000000000202','00000000-0000-4000-8000-000000000115','pending',true,'individual',1,'synthetic-cm113'),
 ('00000000-0000-4000-8000-000000000213','00000000-0000-4000-8000-000000000203','00000000-0000-4000-8000-000000000115','pending',false,'individual',1,'synthetic-cm113'),
 ('00000000-0000-4000-8000-000000000214','00000000-0000-4000-8000-000000000204','00000000-0000-4000-8000-000000000115','pending',false,'team',1,'synthetic-cm113'),
 ('00000000-0000-4000-8000-000000000215','00000000-0000-4000-8000-000000000205','00000000-0000-4000-8000-000000000115','pending',false,'individual',1,'synthetic-cm113'),
 ('00000000-0000-4000-8000-000000000216','00000000-0000-4000-8000-000000000206','00000000-0000-4000-8000-000000000115','pending',false,'individual',1,'synthetic-cm113');
DO $$BEGIN IF EXISTS(SELECT 1 FROM rewards.cm113_registration_receipts) THEN RAISE EXCEPTION 'Pending registration awarded'; END IF; END$$;
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-4000-8000-000000000211';
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-4000-8000-000000000211';
UPDATE public.registrations SET status='approved' WHERE id IN ('00000000-0000-4000-8000-000000000213','00000000-0000-4000-8000-000000000214');
UPDATE public.registrations SET is_reserve=false WHERE id='00000000-0000-4000-8000-000000000212';
DO $$BEGIN IF (SELECT count(*) FROM rewards.cm113_registration_receipts WHERE state='credited')<>1 THEN RAISE EXCEPTION 'Invalid pending/reserve/unmanaged/team award'; END IF; END$$;
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-4000-8000-000000000212';
DO $$BEGIN IF (SELECT count(*) FROM rewards.cm113_registration_receipts WHERE state='credited')<>2 THEN RAISE EXCEPTION 'Reserve approval not credited'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT public.rewards_cm113_configure_rule('tournament_registration',15,true,'Prospective change');
RESET ROLE;
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-4000-8000-000000000215';
DO $$BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.cm113_registration_receipts r ON r.event_id=t.event_id WHERE t.delta_earned=10)<>2 OR (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.cm113_registration_receipts r ON r.event_id=t.event_id WHERE t.delta_earned=15)<>1 THEN RAISE EXCEPTION 'Versioned award amounts'; END IF;
END$$;
-- Simulate a missing wallet award failure without cancelling the registration; repair via the owner-only queue.
CREATE FUNCTION rewards.cm113_fixture_block() RETURNS trigger LANGUAGE plpgsql AS $fn$ BEGIN IF NEW.operation_key LIKE 'cm113-event:%' THEN RAISE EXCEPTION 'Synthetic transient write failure'; END IF; RETURN NEW; END $fn$;
CREATE TRIGGER cm113_fixture_block BEFORE INSERT ON rewards.point_transactions FOR EACH ROW EXECUTE FUNCTION rewards.cm113_fixture_block();
UPDATE public.registrations SET status='approved' WHERE id='00000000-0000-4000-8000-000000000216';
DO $$BEGIN IF NOT EXISTS(SELECT 1 FROM rewards.cm113_registration_receipts WHERE registration_id='00000000-0000-4000-8000-000000000216' AND state='retry') OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id='00000000-0000-4000-8000-000000000216' AND status='approved') THEN RAISE EXCEPTION 'Receipt retry or approved status lost'; END IF; END$$;
DROP TRIGGER cm113_fixture_block ON rewards.point_transactions;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
SELECT * FROM public.rewards_cm113_registration_queue(true);
SELECT * FROM public.rewards_cm113_registration_queue(true);
RESET ROLE;
DO $$BEGIN IF (SELECT count(*) FROM rewards.cm113_registration_receipts WHERE state='credited')<>4 OR (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.cm113_registration_receipts r ON r.event_id=t.event_id WHERE t.delta_earned=15)<>2 THEN RAISE EXCEPTION 'Retry did not credit exactly once'; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000115',false);
DO $$BEGIN IF NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE reason_key='tournament_registration' AND event_title='Synthetic Football' AND earned=10) THEN RAISE EXCEPTION 'Player-facing tournament name missing'; END IF; END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000012',false);
DO $$BEGIN IF EXISTS(SELECT 1 FROM public.rewards_my_history_v2() WHERE event_title='Synthetic Football') THEN RAISE EXCEPTION 'Cross-account tournament award leak'; END IF; END$$;
RESET ROLE;
SELECT 'CM113 R05 approved registration, reserve, historical rule versions, durable retry, owner-only configuration, player title PASS' AS result;
