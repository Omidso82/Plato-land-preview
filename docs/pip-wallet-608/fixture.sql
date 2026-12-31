-- ONLY disposable PostgreSQL database. No production connection.
\set ON_ERROR_STOP on
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE SCHEMA rewards;
CREATE TABLE rewards.players(id uuid PRIMARY KEY);
CREATE TABLE rewards.admin_challenge_prizes(id uuid PRIMARY KEY,player_id uuid REFERENCES rewards.players(id),role text,kind text,cycle_start date,earned_day date,pip integer,delivered_at timestamptz,delivery_note text,delivered_by uuid);
CREATE TABLE rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text);
CREATE TABLE rewards.admin_challenge_matches(id uuid,member_id uuid,admin_id uuid,day date,state text,attempt int);
CREATE FUNCTION rewards.current_actor() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('test.actor',true),'')::uuid$$;
CREATE FUNCTION rewards.cm154_require_member() RETURNS uuid LANGUAGE plpgsql STABLE AS $$BEGIN IF rewards.current_actor() IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF; RETURN rewards.current_actor(); END$$;
CREATE FUNCTION rewards.cm154_require_owner() RETURNS uuid LANGUAGE plpgsql STABLE AS $$BEGIN IF rewards.current_actor() IS DISTINCT FROM '00000000-0000-0000-0000-000000000001'::uuid THEN RAISE EXCEPTION 'forbidden'; END IF; RETURN rewards.current_actor(); END$$;
CREATE FUNCTION rewards.cm154_members() RETURNS TABLE(member_id uuid,display_name text,plato_id text) LANGUAGE sql STABLE AS $$ SELECT id,'Fixture','TEST' FROM rewards.players $$;
\ir candidate.sql
INSERT INTO rewards.players VALUES ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002'),('00000000-0000-0000-0000-000000000003');
INSERT INTO rewards.admin_challenge_prizes(id,player_id,pip,earned_day,delivered_at) VALUES ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',5,current_date,NULL),('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',3,current_date,now());
SET ROLE authenticated;
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000002',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_pip_owner_credit('10000000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'unexpected success'; EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'forbidden' THEN RAISE; END IF; END;
 IF (public.rewards_pip_my_state()->>'available')::int<>0 THEN RAISE EXCEPTION 'bad initial balance'; END IF;
END$$;
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000001',false);
SELECT public.rewards_pip_owner_credit('10000000-0000-0000-0000-000000000001');
DO $$BEGIN
 BEGIN PERFORM public.rewards_pip_owner_credit('10000000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'unexpected success'; EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'already_settled' THEN RAISE; END IF; END;
 BEGIN PERFORM public.rewards_pip_owner_credit('10000000-0000-0000-0000-000000000002'); RAISE EXCEPTION 'unexpected success'; EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'already_settled' THEN RAISE; END IF; END;
 BEGIN PERFORM public.rewards_challenge_owner_delivered('10000000-0000-0000-0000-000000000001','test'); RAISE EXCEPTION 'unexpected success'; EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'wallet_credit_required' THEN RAISE; END IF; END;
END$$;
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000002',false);
SELECT public.rewards_pip_request(3,'20000000-0000-0000-0000-000000000001') AS rid \gset
DO $$BEGIN
 IF (public.rewards_pip_my_state()->>'available')::int<>2 OR (public.rewards_pip_my_state()->>'reserved')::int<>3 THEN RAISE EXCEPTION 'bad reserve'; END IF;
 BEGIN PERFORM public.rewards_pip_request(3,'20000000-0000-0000-0000-000000000002'); RAISE EXCEPTION 'unexpected success'; EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'insufficient_pip' THEN RAISE; END IF; END;
END$$;
SELECT public.rewards_pip_request(3,'20000000-0000-0000-0000-000000000001')=:'rid'::uuid AS same_request \gset
\if :same_request
\else
\quit 1
\endif
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000001',false);
SELECT public.rewards_pip_owner_decide(:'rid','rejected','fixture');
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000002',false);
DO $$BEGIN IF (public.rewards_pip_my_state()->>'available')::int<>5 THEN RAISE EXCEPTION 'rejection did not restore balance'; END IF; END$$;
SELECT public.rewards_pip_request(5,'20000000-0000-0000-0000-000000000003') AS rid2 \gset
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000001',false);
SELECT public.rewards_pip_owner_decide(:'rid2','delivered','fixture only');
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000002',false);
DO $$BEGIN IF (public.rewards_pip_my_state()->>'spent')::int<>5 OR (public.rewards_pip_my_state()->>'available')::int<>0 THEN RAISE EXCEPTION 'bad delivery'; END IF; END$$;
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000003',false);
DO $$BEGIN IF (public.rewards_pip_my_state()->>'earned')::int<>0 OR jsonb_array_length(public.rewards_pip_my_state()->'requests')<>0 THEN RAISE EXCEPTION 'cross-account leak'; END IF; END$$;
RESET ROLE;
DO $$BEGIN
 IF has_table_privilege('authenticated','rewards.pip_redemptions','SELECT') OR has_table_privilege('authenticated','rewards.pip_redemptions','INSERT') THEN RAISE EXCEPTION 'direct access'; END IF;
 IF has_function_privilege('anon','public.rewards_pip_my_state()','EXECUTE') OR has_function_privilege('anon','public.rewards_pip_owner_credit(uuid)','EXECUTE') THEN RAISE EXCEPTION 'anon grant'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.admin_challenge_prizes WHERE pip_credited_at IS NOT NULL AND delivered_at IS NOT NULL) THEN RAISE EXCEPTION 'double settlement'; END IF;
END$$;
-- Prepare a fresh fixture balance for concurrent request test.
INSERT INTO rewards.admin_challenge_prizes(id,player_id,pip,earned_day) VALUES ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003',5,current_date);
SELECT set_config('test.actor','00000000-0000-0000-0000-000000000001',false);
SELECT public.rewards_pip_owner_credit('10000000-0000-0000-0000-000000000003');
SELECT 'PIP WALLET FIXTURE PASS' AS result;
