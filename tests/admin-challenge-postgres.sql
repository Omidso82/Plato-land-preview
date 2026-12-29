\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA rewards; CREATE SCHEMA private;
CREATE ROLE p08_ir_service NOLOGIN;
CREATE TABLE private.telegram_center_delivery(template text CHECK(template IN ('registration','predictions','prediction_results','prediction_ballots','active_ids','club_activity','club_rewards','club_report','news')));
CREATE FUNCTION private.has_role(text[]) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT current_setting('request.jwt.claim.sub',true)='00000000-0000-0000-0000-000000000008'$$;
GRANT USAGE ON SCHEMA private TO p08_ir_service;
CREATE TABLE rewards.players(id uuid PRIMARY KEY,status text NOT NULL,auth_user_id uuid);
CREATE TABLE rewards.wallets(player_id uuid PRIMARY KEY REFERENCES rewards.players(id),lifetime_earned bigint NOT NULL CHECK(lifetime_earned>=0),available bigint NOT NULL CHECK(available>=0),reserved bigint NOT NULL CHECK(reserved>=0),spent bigint NOT NULL CHECK(spent>=0),updated_at timestamptz NOT NULL DEFAULT now(),CHECK(lifetime_earned=available+reserved+spent));
CREATE TABLE rewards.activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid REFERENCES rewards.players(id),event_type text,event_key text,occurred_at timestamptz,activity_date date,source_ref text,status text,UNIQUE(player_id,event_type,event_key),UNIQUE(id,player_id));
CREATE TABLE rewards.point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid REFERENCES rewards.players(id),operation_key text UNIQUE NOT NULL,delta_earned bigint NOT NULL,delta_available bigint NOT NULL,delta_reserved bigint NOT NULL,delta_spent bigint NOT NULL,reason text,actor_id uuid,event_id uuid,rule_version_id uuid,created_at timestamptz DEFAULT now(),FOREIGN KEY(event_id,player_id) REFERENCES rewards.activity_events(id,player_id),CHECK(delta_earned=delta_available+delta_reserved+delta_spent));
CREATE TABLE rewards.cm113_event_details(event_id uuid PRIMARY KEY REFERENCES rewards.activity_events(id),player_id uuid,public_title text NOT NULL,public_note text);
CREATE TABLE rewards.audit_logs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb DEFAULT '{}');
CREATE TABLE rewards.system_settings(id int PRIMARY KEY,mode text); INSERT INTO rewards.system_settings VALUES(1,'active');
CREATE TABLE rewards.persian_calendar(archive_date text,gregorian_date date); INSERT INTO rewards.persian_calendar SELECT to_char(x,'YYYY-MM-DD'),x::date FROM generate_series(now()-interval '400 days',now()+interval '400 days',interval '1 day') x;
CREATE TABLE rewards.fixture_profiles(id uuid PRIMARY KEY,display_name text,plato_id text);
INSERT INTO rewards.fixture_profiles SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'Fixture '||i,'fixture_'||i FROM generate_series(1,8) i;
INSERT INTO rewards.players SELECT id,'active',id FROM rewards.fixture_profiles;
INSERT INTO rewards.wallets(player_id,lifetime_earned,available,reserved,spent) SELECT id,CASE WHEN plato_id='fixture_5' THEN 0 ELSE 10 END,CASE WHEN plato_id='fixture_5' THEN 0 ELSE 10 END,0,0 FROM rewards.fixture_profiles;
CREATE FUNCTION rewards.current_actor() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
CREATE FUNCTION rewards.cm154_members() RETURNS TABLE(member_id uuid,account_id uuid,display_name text,plato_id text,normalized_id text,total bigint,avatar_key text) LANGUAGE sql STABLE AS $$SELECT p.id,p.id,f.display_name,f.plato_id,lower(f.plato_id),w.lifetime_earned,NULL::text FROM rewards.players p JOIN rewards.fixture_profiles f ON f.id=p.id JOIN rewards.wallets w ON w.player_id=p.id WHERE p.status='active'$$;
CREATE FUNCTION rewards.cm154_require_member() RETURNS uuid LANGUAGE plpgsql STABLE AS $$DECLARE v uuid;BEGIN SELECT member_id INTO v FROM rewards.cm154_members() WHERE account_id=rewards.current_actor();IF v IS NULL THEN RAISE EXCEPTION 'member required' USING ERRCODE='42501';END IF;RETURN v;END$$;
CREATE FUNCTION rewards.cm154_require_owner() RETURNS uuid LANGUAGE plpgsql AS $$BEGIN IF rewards.current_actor() IS DISTINCT FROM '00000000-0000-0000-0000-000000000008'::uuid THEN RAISE EXCEPTION 'owner required' USING ERRCODE='42501';END IF;PERFORM 1 FROM rewards.fixture_profiles WHERE id=rewards.current_actor() FOR SHARE;RETURN rewards.current_actor();END$$;
CREATE FUNCTION rewards.report_mode_is_active() RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER AS $$BEGIN PERFORM pg_advisory_xact_lock(hashtextextended('rewards.system.mode',0));RETURN (SELECT mode='active' FROM rewards.system_settings WHERE id=1);END$$;
CREATE FUNCTION rewards.post_delta(p_player uuid,p_key text,p_earned bigint,p_available bigint,p_reserved bigint,p_spent bigint,p_reason text,p_actor uuid,p_event uuid,p_version uuid) RETURNS uuid LANGUAGE plpgsql AS $$DECLARE old_row rewards.point_transactions%ROWTYPE;result_id uuid;BEGIN PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found';END IF;SELECT * INTO old_row FROM rewards.point_transactions WHERE operation_key=p_key;IF FOUND THEN IF ROW(old_row.player_id,old_row.delta_earned,old_row.delta_available,old_row.delta_reserved,old_row.delta_spent,old_row.reason,old_row.actor_id,old_row.event_id,old_row.rule_version_id) IS DISTINCT FROM ROW(p_player,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) THEN RAISE EXCEPTION 'Operation key conflict';END IF;RETURN old_row.id;END IF;INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,reason,actor_id,event_id,rule_version_id) VALUES(p_player,p_key,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) RETURNING id INTO result_id;UPDATE rewards.wallets SET lifetime_earned=lifetime_earned+p_earned,available=available+p_available,reserved=reserved+p_reserved,spent=spent+p_spent,updated_at=now() WHERE player_id=p_player;RETURN result_id;END$$;
\ir ../supabase/migrations/20261228230000_admin_challenge.sql
\ir ../supabase/migrations/20261229001500_admin_challenge_owner_rpc.sql
CREATE FUNCTION public.ac_assert(ok boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',msg;END IF;END$$;
CREATE FUNCTION public.fixture_actor(n int) RETURNS text LANGUAGE sql AS $$SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-'||lpad(n::text,12,'0'),false)$$;
-- PostgREST POST chooses read-write only for VOLATILE RPCs.
SELECT public.ac_assert((SELECT provolatile='v' AND prosecdef FROM pg_proc WHERE oid='public.rewards_challenge_owner_state(date,integer)'::regprocedure),'owner RPC must allow permission row locking in a POST');
SET ROLE anon;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_state();RAISE EXCEPTION 'anonymous owner state accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.ac_assert((public.rewards_challenge_public()->>'enabled')::boolean=false,'disabled by default');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),1);RAISE EXCEPTION 'anonymous spin accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
RESET ROLE;SET ROLE authenticated;SELECT public.fixture_actor(1);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_state();RAISE EXCEPTION 'nonowner state accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_config(true,'every_win',8);RAISE EXCEPTION 'owner accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;BEGIN PERFORM count(*) FROM rewards.admin_challenge_matches;RAISE EXCEPTION 'table leak';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_admin('fixture_2',2,1,'[{"name":"Tank","rules":"Best of 3"}]',true);
SELECT public.rewards_challenge_owner_admin('fixture_3',4,1,'[{"name":"Domino","rules":"5 points"},{"name":"Football","rules":"3 goals"}]',true);
SELECT public.rewards_challenge_owner_config(true,'every_win',8);
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_public()->'slots')=2,'two slots');
SELECT public.fixture_actor(1);
SELECT public.rewards_challenge_spin('10000000-0000-0000-0000-000000000001',1) match1 \gset
SELECT public.ac_assert(public.rewards_challenge_spin('10000000-0000-0000-0000-000000000001',1)=:'match1'::uuid,'first spin retry');
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_public()->'slots')=1,'capacity reserved immediately');
SELECT public.rewards_challenge_spin('10000000-0000-0000-0000-000000000002',2) match2 \gset
SELECT public.ac_assert(public.rewards_challenge_spin('10000000-0000-0000-0000-000000000002',2)=:'match2'::uuid,'reroll retry');
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=8,'one debit only');
RESET ROLE;
SELECT public.ac_assert((SELECT admin_id FROM rewards.admin_challenge_matches WHERE id=:'match1')<>(SELECT admin_id FROM rewards.admin_challenge_matches WHERE id=:'match2'),'different admin');
SELECT admin_id AS chosen FROM rewards.admin_challenge_matches WHERE id=:'match2' \gset
SELECT public.ac_assert((SELECT state='rerolled' FROM rewards.admin_challenge_matches WHERE id=:'match1'),'previous reservation released');
SET ROLE authenticated;SELECT public.fixture_actor(4);
DO $$DECLARE m uuid;BEGIN SELECT public.rewards_challenge_spin('10000000-0000-0000-0000-000000000004',1) INTO m;BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),2);RAISE EXCEPTION 'reroll accepted despite full capacity';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'no_capacity' THEN RAISE;END IF;END;END$$;
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_public()->'slots')=0,'all capacity filled');
SELECT public.fixture_actor(1);
SELECT public.ac_assert(public.rewards_challenge_action(:'match2','start')='started','start locks reroll');
SELECT public.fixture_actor(6);
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_state()->'member_matches')=0 AND jsonb_array_length(public.rewards_challenge_state()->'admin_matches')=0,'no other matches visible');
RESET ROLE;
SELECT set_config('fixture.match',:'match2',false); SET ROLE authenticated;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'confirm');RAISE EXCEPTION 'IDOR accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT set_config('request.jwt.claim.sub',:'chosen',false);
SELECT public.ac_assert(public.rewards_challenge_action(:'match2','submit','member','3-1')='submitted','submit');
SELECT public.fixture_actor(1);
SELECT public.ac_assert(public.rewards_challenge_action(:'match2','confirm')='settled','confirm');
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=13,'five points awarded exactly');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'confirm');RAISE EXCEPTION 'duplicate accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$$;
RESET ROLE;
SELECT public.ac_assert((SELECT count(*) FROM rewards.point_transactions WHERE operation_key LIKE 'admin-challenge:%')=2,'two transactions only');
-- Synthetic seven prior days from same participant; independent of live clock and real data.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,settled_at)
SELECT gen_random_uuid(),rewards.ac_day()-n,'00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002',1,'every_win',2,'Fixture','Rules','Member','fixture_7','Admin','fixture_2','settled','member',now() FROM generate_series(1,7) n;
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000007','member');
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000007','member');
SELECT public.ac_assert((SELECT count(*)=3 AND sum(pip)=5 FROM rewards.admin_challenge_prizes WHERE player_id='00000000-0000-0000-0000-000000000007'),'3/5/7 tiers cumulative exactly 5');
SET ROLE authenticated;SELECT public.fixture_actor(8);
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_owner_state()->'admins')=2,'owner state');
SELECT public.rewards_challenge_owner_config(false,'every_win',8);
RESET ROLE;
SELECT public.ac_assert((SELECT enabled=false FROM rewards.admin_challenge_settings),'owner can stop');
-- Insufficient points must leave the first reservation and wallet unchanged.
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_admin('fixture_2',2,10,'[{"name":"Tank","rules":"Best of 3"}]',true);
SELECT public.rewards_challenge_owner_admin('fixture_3',4,10,'[{"name":"Domino","rules":"5 points"}]',true);
SELECT public.rewards_challenge_owner_config(true,'first_match',0);
SELECT public.fixture_actor(5);
SELECT public.rewards_challenge_spin('10000000-0000-0000-0000-000000000005',1) match5 \gset
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),2);RAISE EXCEPTION 'insufficient funds accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'insufficient_points' THEN RAISE;END IF;END;END$$;
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=0,'balance never negative');
RESET ROLE;
SELECT public.ac_assert((SELECT state='reserved' FROM rewards.admin_challenge_matches WHERE id=:'match5'),'failed reroll leaves reservation');
-- Complete a later match first: admin's first-match-mode award must wait for
-- the chronological first match, and only that match may increase the streak.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,submitted_at,created_at)
VALUES
(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000006',1,'first_match',6,'Fixture','Rules','Member 1','fixture_1','Admin 6','fixture_6','submitted','admin',now(),now()-interval '2 hours'),
(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000006',1,'first_match',6,'Fixture','Rules','Member 4','fixture_4','Admin 6','fixture_6','submitted','admin',now(),now()-interval '1 hour');
SELECT id AS later FROM rewards.admin_challenge_matches WHERE admin_id='00000000-0000-0000-0000-000000000006' AND member_id='00000000-0000-0000-0000-000000000004' \gset
SELECT id AS earlier FROM rewards.admin_challenge_matches WHERE admin_id='00000000-0000-0000-0000-000000000006' AND member_id='00000000-0000-0000-0000-000000000001' \gset
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_action(:'later','resolve','admin','3-1','fixture late result');
RESET ROLE;
SELECT public.ac_assert((SELECT available=10 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000006'),'later match does not award first-match points');
SET ROLE authenticated;
SELECT public.rewards_challenge_action(:'earlier','resolve','admin','3-0','fixture first result');
RESET ROLE;
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000006'),'first match only awards five points');
SELECT public.ac_assert((SELECT length=1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000006' AND role='admin'),'one streak day only');
SET ROLE authenticated;SELECT public.fixture_actor(8);SELECT public.rewards_challenge_owner_config(false,'first_match',0);RESET ROLE;

SET ROLE p08_ir_service; SELECT public.fixture_actor(8);
SELECT public.ac_assert((private.telegram_center_challenge_source('challenge_daily')#>>'{challenge,played}')::int=1,'Telegram final results');
SELECT public.fixture_actor(1);
DO $$BEGIN BEGIN PERFORM private.telegram_center_challenge_source('challenge_daily');RAISE EXCEPTION 'Telegram unauthorized';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
RESET ROLE;
SELECT 'ADMIN_CHALLENGE_DB_PASS';
