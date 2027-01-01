-- ISOLATED synthetic PostgreSQL fixture; never run against a live database.
\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA private;
CREATE SCHEMA rewards;
CREATE TABLE rewards.fixture_players(id uuid PRIMARY KEY,link uuid NOT NULL,plato text UNIQUE NOT NULL,available bigint NOT NULL,active boolean NOT NULL DEFAULT true);
INSERT INTO rewards.fixture_players VALUES
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011','synthetic_one',30,true),
 ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000012','synthetic_two',40,true);
CREATE TABLE rewards.activity_events(player_id uuid NOT NULL,event_type text NOT NULL,event_key text NOT NULL,UNIQUE(player_id,event_type,event_key));
CREATE TABLE rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
CREATE TABLE rewards.fixture_receipts(token uuid PRIMARY KEY,player_id uuid,points bigint,title text);
CREATE TABLE rewards.fixture_mode(active boolean NOT NULL);
INSERT INTO rewards.fixture_mode VALUES(true);
-- Mock only the pre-existing CM113 API contract. The production integration suite still must use real CM113.
CREATE FUNCTION private.cm113_assert_owner() RETURNS uuid LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $$
BEGIN
 IF current_setting('fixture.actor',true) IS DISTINCT FROM 'fixture-owner' THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
 RETURN '00000000-0000-0000-0000-000000000099'::uuid;
END $$;
CREATE FUNCTION private.cm113_manual_target(p_plato_id text) RETURNS TABLE(player_id uuid,link_id uuid,normalized_id text,display_name text,available bigint)
LANGUAGE sql SET search_path TO 'pg_catalog' AS $$ SELECT id,link,plato,plato,available FROM rewards.fixture_players WHERE active AND plato=lower(p_plato_id) $$;
CREATE FUNCTION rewards.report_mode_is_active() RETURNS boolean LANGUAGE sql SET search_path TO 'pg_catalog' AS $$ SELECT active FROM rewards.fixture_mode $$;
CREATE FUNCTION public.rewards_cm113_manual_apply(p_token uuid,p_plato_id text,p_kind text,p_points bigint,p_event_date date,p_title text,p_note text,p_expected_player uuid,p_expected_link uuid,p_expected_available bigint)
RETURNS TABLE(outcome text,applied bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE target record;
BEGIN
 PERFORM private.cm113_assert_owner();
 IF p_kind<>'challenge_award' OR NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'fixture invalid'; END IF;
 SELECT * INTO STRICT target FROM private.cm113_manual_target(p_plato_id);
 IF ROW(target.player_id,target.link_id,target.available) IS DISTINCT FROM ROW(p_expected_player,p_expected_link,p_expected_available) THEN RAISE EXCEPTION 'fixture stale'; END IF;
 IF p_note='fixture forced failure' THEN RAISE EXCEPTION 'fixture forced failure'; END IF;
 INSERT INTO rewards.activity_events VALUES(target.player_id,p_kind,'challenge:'||p_event_date::text||':'||lower(btrim(p_title)));
 INSERT INTO rewards.fixture_receipts VALUES(p_token,target.player_id,p_points,p_title);
 UPDATE rewards.fixture_players SET available=available+p_points WHERE id=target.player_id;
 RETURN QUERY SELECT 'applied'::text,p_points;
END $$;
\ir candidate.sql
DO $$
DECLARE q jsonb; repeat_q jsonb;
BEGIN
 IF has_table_privilege('authenticated','private.club_award_batch_drafts','SELECT') OR has_function_privilege('authenticated','private.club_award_batch_prepare(uuid,date,text,jsonb)','EXECUTE') OR has_function_privilege('anon','public.rewards_club_award_batch_decide(uuid,text,boolean)','EXECUTE') OR has_function_privilege('service_role','public.rewards_club_award_batch_list()','EXECUTE') THEN RAISE EXCEPTION 'ACL leak'; END IF;
 q:=private.club_award_batch_prepare('10000000-0000-0000-0000-000000000001','2020-01-01','fixture success','[{"plato_id":"synthetic_one","points":10,"note":"one"},{"plato_id":"synthetic_two","points":5,"note":"two"}]');
 repeat_q:=private.club_award_batch_prepare('10000000-0000-0000-0000-000000000001','2020-01-01','fixture success','[{"plato_id":"synthetic_one","points":10,"note":"one"},{"plato_id":"synthetic_two","points":5,"note":"two"}]');
 IF q<>repeat_q OR q->>'status'<>'pending' OR (q->>'total_points')::int<>15 OR EXISTS(SELECT 1 FROM rewards.fixture_receipts) OR (SELECT sum(available) FROM rewards.fixture_players)<>70 THEN RAISE EXCEPTION 'prepare/dedup/zero delta failed'; END IF;
 BEGIN
   PERFORM private.club_award_batch_prepare('10000000-0000-0000-0000-000000000001','2020-01-01','fixture other','[{"plato_id":"synthetic_one","points":10,"note":"one"}]');
   RAISE EXCEPTION 'expected token conflict';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
   PERFORM private.club_award_batch_prepare('10000000-0000-0000-0000-000000000009','2020-01-01','fixture invalid','[{"plato_id":"synthetic_one","points":21,"note":"one"}]');
   RAISE EXCEPTION 'expected cap denial';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid award amount or note' THEN RAISE; END IF; END;
END $$;
SET ROLE authenticated;
SELECT set_config('fixture.actor','fixture-member',false);
DO $$ BEGIN
 BEGIN PERFORM public.rewards_club_award_batch_list(); RAISE EXCEPTION 'expected owner denial'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.rewards_club_award_batch_decide('10000000-0000-0000-0000-000000000001',repeat('0',64),true); RAISE EXCEPTION 'expected owner denial'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('fixture.actor','fixture-owner',false);
DO $$
DECLARE b jsonb; result jsonb;
BEGIN
 b:=public.rewards_club_award_batch_list()->0;
 IF b->>'id'<>'10000000-0000-0000-0000-000000000001' OR (b->'items'->0 ? 'token') OR (b->'items'->0 ? 'player_id') OR (b->'items'->0 ? 'link_id') THEN RAISE EXCEPTION 'preview invalid'; END IF;
 BEGIN PERFORM public.rewards_club_award_batch_decide((b->>'id')::uuid,repeat('0',64),true); RAISE EXCEPTION 'expected digest denial';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Preview mismatch' THEN RAISE; END IF; END;
 result:=public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true);
 IF result->>'status'<>'applied' OR (result->>'points')::int<>15 THEN RAISE EXCEPTION 'apply failed'; END IF;
 result:=public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true);
 IF result->>'status'<>'already_applied' OR public.rewards_club_award_batch_list()<>'[]'::jsonb THEN RAISE EXCEPTION 'replay/list failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.fixture_receipts)<>2 OR (SELECT sum(available) FROM rewards.fixture_players)<>85 OR (SELECT count(*) FROM rewards.audit_logs WHERE action='club.award.batch.approve')<>1 THEN RAISE EXCEPTION 'ledger/audit arithmetic failed'; END IF;
END $$;
SELECT private.club_award_batch_prepare('10000000-0000-0000-0000-000000000002','2020-01-01','fixture atomic','[{"plato_id":"synthetic_one","points":5,"note":"one"},{"plato_id":"synthetic_two","points":5,"note":"fixture forced failure"}]');
SET ROLE authenticated;
DO $$
DECLARE b jsonb;
BEGIN
 b:=public.rewards_club_award_batch_list()->0;
 BEGIN PERFORM public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true); RAISE EXCEPTION 'expected fixture failure';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'fixture forced failure' THEN RAISE; END IF; END;
 IF (public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',false)->>'status')<>'rejected' THEN RAISE EXCEPTION 'reject failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.fixture_receipts)<>2 OR (SELECT sum(available) FROM rewards.fixture_players)<>85 OR (SELECT count(*) FROM rewards.activity_events)<>2 THEN RAISE EXCEPTION 'atomic rollback failed'; END IF;
END $$;
SELECT 'PASS: isolated batch contract / prepare / ACL / owner denial / digest / approval / replay / atomic rollback / reject' AS result;
