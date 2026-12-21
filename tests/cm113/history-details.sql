\set ON_ERROR_STOP on
\ir ../cm112/instant-activity.sql
CREATE ROLE rewards_api_reader NOLOGIN NOBYPASSRLS;
GRANT USAGE ON SCHEMA rewards TO rewards_api_reader;
GRANT SELECT ON rewards.players,rewards.identity_links,rewards.point_transactions TO rewards_api_reader;
ALTER TABLE rewards.activity_events ADD UNIQUE(id,player_id);
ALTER TABLE rewards.activity_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.point_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.identity_links ENABLE ROW LEVEL SECURITY;
CREATE POLICY api_reader ON rewards.point_transactions TO rewards_api_reader USING (true);
CREATE POLICY api_reader ON rewards.players TO rewards_api_reader USING (true);
CREATE POLICY api_reader ON rewards.identity_links TO rewards_api_reader USING (true);
\ir ../../supabase/migrations/20261221113000_rewards_history_details.sql
DO $$BEGIN
 IF has_function_privilege('anon','public.rewards_my_history_v2(integer,integer)','EXECUTE') OR has_function_privilege('service_role','public.rewards_my_history_v2(integer,integer)','EXECUTE') OR NOT has_function_privilege('authenticated','public.rewards_my_history_v2(integer,integer)','EXECUTE') OR has_schema_privilege('rewards_api_reader','public','CREATE') THEN RAISE EXCEPTION 'history ACL failure'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
DO $$BEGIN
 IF (SELECT count(*) FROM public.rewards_my_history_v2())<>1 OR NOT EXISTS(SELECT 1 FROM public.rewards_my_history_v2() h WHERE h.reason_key='daily_activity' AND h.source_key='scanner' AND h.earned=10) THEN RAISE EXCEPTION 'scanner history ownership/reason failure'; END IF;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000014',false);
DO $$BEGIN
 IF EXISTS(SELECT 1 FROM public.rewards_my_history_v2()) THEN RAISE EXCEPTION 'transferred identity leaks history'; END IF;
END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000099',false);
DO $$BEGIN
 IF EXISTS(SELECT 1 FROM public.rewards_my_history_v2()) THEN RAISE EXCEPTION 'nonmember history leak'; END IF;
END$$;
SELECT set_config('request.jwt.claim.sub','',false);
DO $$BEGIN
 BEGIN PERFORM public.rewards_my_history_v2(); RAISE EXCEPTION 'missing actor accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
RESET ROLE;
SELECT 'CM113 history reason/source, CM112 regression, row isolation, ACL PASS' AS result;
