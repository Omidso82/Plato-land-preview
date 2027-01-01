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
INSERT INTO rewards.fixture_profiles SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'Fixture '||i,'fixture_'||i FROM generate_series(1,11) i;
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
\ir ../supabase/migrations/20261229103000_admin_challenge_daily_win.sql
\ir ../ops/rewards/admin-challenge-daily-win-rollback.sql
\ir ../supabase/migrations/20261229103000_admin_challenge_daily_win.sql
\ir ../supabase/migrations/20261229190000_admin_challenge_result_operators.sql
\ir ../supabase/migrations/20261229220000_admin_challenge_admin_finalization.sql
CREATE FUNCTION public.ac_assert(ok boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',msg;END IF;END$$;
CREATE FUNCTION public.fixture_actor(n int) RETURNS text LANGUAGE sql AS $$SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-'||lpad(n::text,12,'0'),false)$$;
-- PostgREST POST chooses read-write only for VOLATILE RPCs.
SELECT public.ac_assert((SELECT provolatile='v' AND prosecdef FROM pg_proc WHERE oid='public.rewards_challenge_owner_state(date,integer)'::regprocedure),'owner RPC must allow permission row locking in a POST');
SELECT public.ac_assert((SELECT admin_win_mode='daily_win' AND monthly_prize_pip=10 AND NOT enabled FROM rewards.admin_challenge_settings WHERE id),'migration sets approved rules but stays disabled');
SET ROLE anon;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_state();RAISE EXCEPTION 'anonymous owner state accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.ac_assert((public.rewards_challenge_public()->>'enabled')::boolean=false,'disabled by default');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),1);RAISE EXCEPTION 'anonymous spin accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
RESET ROLE;SET ROLE authenticated;SELECT public.fixture_actor(1);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_state();RAISE EXCEPTION 'nonowner state accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_config(true,'daily_win',10);RAISE EXCEPTION 'owner accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;BEGIN PERFORM count(*) FROM rewards.admin_challenge_matches;RAISE EXCEPTION 'table leak';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_admin('fixture_2',2,1,'[{"name":"Tank","rules":"Best of 3"}]',true);
SELECT public.rewards_challenge_owner_admin('fixture_3',4,1,'[{"name":"Domino","rules":"5 points"},{"name":"Football","rules":"3 goals"}]',true);
SELECT public.rewards_challenge_owner_config(true,'daily_win',10);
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
SELECT set_config('fixture.match',:'match2',false);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'start');RAISE EXCEPTION 'member starts game';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT set_config('request.jwt.claim.sub',:'chosen',false);
SELECT public.ac_assert(public.rewards_challenge_action(:'match2','start')='started','assigned admin starts and locks reroll');
SELECT public.fixture_actor(6);
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_state()->'member_matches')=0 AND jsonb_array_length(public.rewards_challenge_state()->'admin_matches')=0,'no other matches visible');
RESET ROLE;
SELECT set_config('fixture.match',:'match2',false); SET ROLE authenticated;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'confirm');RAISE EXCEPTION 'IDOR accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
-- Narrow permission: no self-grant, no direct rows, no other-match submit before grant.
SELECT public.ac_assert(NOT public.rewards_challenge_results_access(),'ordinary member cannot access delegate results');
DO $$BEGIN
 BEGIN PERFORM public.rewards_challenge_owner_result_grant('fixture_6');RAISE EXCEPTION 'self grant accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_results_state();RAISE EXCEPTION 'state leak';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.match')::uuid,'member','3-1');RAISE EXCEPTION 'unauthorized submission';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM count(*) FROM rewards.admin_challenge_result_operators;RAISE EXCEPTION 'operator table leak';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END$$;
SELECT public.fixture_actor(8);
SELECT public.ac_assert(public.rewards_challenge_owner_result_grant('fixture_6'),'owner grants operator');
SELECT public.ac_assert(NOT public.rewards_challenge_owner_result_grant('fixture_6'),'duplicate grant idempotent');
SELECT public.ac_assert(public.rewards_challenge_owner_result_grant('fixture_1'),'own-member boundary fixture');
SELECT public.fixture_actor(1);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.match')::uuid,'member','3-1');RAISE EXCEPTION 'own member result accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(6);
SELECT public.ac_assert(public.rewards_challenge_results_access(),'delegate access');
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_results_state(NULL,0,'awaiting')->'matches')=2,'delegate sees all pending games');
DO $$BEGIN
 BEGIN PERFORM public.rewards_challenge_owner_state();RAISE EXCEPTION 'owner privilege escalated';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'resolve','member','3-1','fixture');RAISE EXCEPTION 'delegate resolution accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'void',NULL,NULL,'fixture');RAISE EXCEPTION 'delegate void accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.match')::uuid,'draw','0-0');RAISE EXCEPTION 'invalid winner accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_action' THEN RAISE;END IF;END;
END$$;
SELECT public.ac_assert(public.rewards_challenge_results_submit(:'match2','member','3-1')='settled','delegate finalizes immediately');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.match')::uuid,'admin','3-0');RAISE EXCEPTION 'overwrote submitted result';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$$;
RESET ROLE;
SELECT public.ac_assert((SELECT count(*) FROM rewards.point_transactions WHERE operation_key LIKE 'admin-challenge:%')=2,'delegate finalizes and awards immediately');
SELECT public.ac_assert(EXISTS(SELECT 1 FROM rewards.audit_logs WHERE action='admin_challenge.delegate_submit' AND actor_id='00000000-0000-0000-0000-000000000006' AND entity_id=:'match2'),'delegate actor recorded');
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.ac_assert(public.rewards_challenge_owner_result_revoke((SELECT (x->>'id')::uuid FROM jsonb_array_elements(public.rewards_challenge_owner_result_operators()) x WHERE x->>'plato_id'='fixture_6')),'owner revokes delegate');
SELECT public.fixture_actor(6);
SELECT public.ac_assert(NOT public.rewards_challenge_results_access(),'revoked access');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_results_state();RAISE EXCEPTION 'revoked reader accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.match')::uuid,'member','3-1');RAISE EXCEPTION 'revoked writer accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(1);
DO $$BEGIN
 BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'confirm');RAISE EXCEPTION 'member confirmation accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'dispute',NULL,NULL,'fixture');RAISE EXCEPTION 'member dispute accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.match')::uuid,'submit','member','3-1');RAISE EXCEPTION 'member submit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END$$;
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=13,'five points awarded exactly');

RESET ROLE;
SELECT public.ac_assert((SELECT count(*) FROM rewards.point_transactions WHERE operation_key LIKE 'admin-challenge:%')=2,'two transactions only');
-- Synthetic seven prior days from same participant; independent of live clock and real data.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,settled_at)
SELECT gen_random_uuid(),rewards.ac_day()-n,'00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002',1,'daily_win',2,'Fixture','Rules','Member','fixture_7','Admin','fixture_2','settled','member',now() FROM generate_series(1,7) n;
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000007','member');
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000007','member');
SELECT public.ac_assert((SELECT count(*)=3 AND sum(pip)=5 FROM rewards.admin_challenge_prizes WHERE player_id='00000000-0000-0000-0000-000000000007'),'3/5/7 tiers cumulative exactly 5');
SET ROLE authenticated;SELECT public.fixture_actor(8);
SELECT public.ac_assert(jsonb_array_length(public.rewards_challenge_owner_state()->'admins')=2,'owner state');
SELECT public.rewards_challenge_owner_config(false,'daily_win',10);
RESET ROLE;
SELECT public.ac_assert((SELECT enabled=false FROM rewards.admin_challenge_settings),'owner can stop');
-- Insufficient points must leave the first reservation and wallet unchanged.
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_admin('fixture_2',2,10,'[{"name":"Tank","rules":"Best of 3"}]',true);
SELECT public.rewards_challenge_owner_admin('fixture_3',4,10,'[{"name":"Domino","rules":"5 points"}]',true);
SELECT public.rewards_challenge_owner_config(true,'daily_win',10);
SELECT public.fixture_actor(5);
SELECT public.rewards_challenge_spin('10000000-0000-0000-0000-000000000005',1) match5 \gset
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),2);RAISE EXCEPTION 'insufficient funds accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'insufficient_points' THEN RAISE;END IF;END;END$$;
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=0,'balance never negative');
RESET ROLE;
SELECT public.ac_assert((SELECT state='reserved' FROM rewards.admin_challenge_matches WHERE id=:'match5'),'failed reroll leaves reservation');
-- Confirm a later match first: daily award must not depend on chronological first match.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,submitted_at,created_at)
VALUES
(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000006',1,'daily_win',6,'Fixture','Rules','Member 1','fixture_1','Admin 6','fixture_6','submitted','admin',now(),now()-interval '2 hours'),
(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000006',1,'daily_win',6,'Fixture','Rules','Member 4','fixture_4','Admin 6','fixture_6','submitted','admin',now(),now()-interval '1 hour');
SELECT id AS later FROM rewards.admin_challenge_matches WHERE admin_id='00000000-0000-0000-0000-000000000006' AND member_id='00000000-0000-0000-0000-000000000004' \gset
SELECT id AS earlier FROM rewards.admin_challenge_matches WHERE admin_id='00000000-0000-0000-0000-000000000006' AND member_id='00000000-0000-0000-0000-000000000001' \gset
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_action(:'later','resolve','admin','3-1','fixture late result');
RESET ROLE;
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000006'),'first confirmed win awards daily points even when later match');
SET ROLE authenticated;
SELECT public.rewards_challenge_action(:'earlier','resolve','admin','3-0','fixture first result');
RESET ROLE;
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000006'),'second win same day adds no extra points');
SELECT public.ac_assert((SELECT length=1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000006' AND role='admin'),'one streak day only');
-- Today: first loss cannot prematurely reset the admin's streak; later win awards once.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,submitted_at,created_at)
SELECT gen_random_uuid(),rewards.ac_day(),format('00000000-0000-0000-0000-%s',lpad(n::text,12,'0'))::uuid,'00000000-0000-0000-0000-000000000006',1,'daily_win',6,'Fixture','Rules','Member','fixture_'||n,'Admin 6','fixture_6','submitted',CASE WHEN n=9 THEN 'member' ELSE 'admin' END,now(),now()+n*interval '1 second' FROM generate_series(9,11) n;
SELECT id AS lost FROM rewards.admin_challenge_matches WHERE day=rewards.ac_day() AND member_plato='fixture_9' \gset
SELECT id AS won FROM rewards.admin_challenge_matches WHERE day=rewards.ac_day() AND member_plato='fixture_10' \gset
SELECT id AS extra FROM rewards.admin_challenge_matches WHERE day=rewards.ac_day() AND member_plato='fixture_11' \gset
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_action(:'lost','resolve','member','3-1','fixture first loss');
RESET ROLE;
SELECT public.ac_assert((SELECT last_day=rewards.ac_day()-1 AND length=1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000006' AND role='admin'),'loss today does not finalize date');
SET ROLE authenticated;
SELECT public.rewards_challenge_action(:'won','resolve','admin','3-1','fixture later win');
SELECT public.rewards_challenge_action(:'extra','resolve','admin','3-0','fixture extra win');
RESET ROLE;
SELECT public.ac_assert((SELECT available=20 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000006'),'five points per winning date only');
SELECT public.ac_assert((SELECT length=2 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000006' AND role='admin'),'later win extends streak even after loss');
SELECT public.ac_assert((SELECT count(*)=2 FROM rewards.point_transactions WHERE player_id='00000000-0000-0000-0000-000000000006' AND operation_key LIKE 'admin-challenge:admin-day:%'),'exactly two daily transactions');
SELECT public.ac_assert((SELECT count(*)=4 FROM rewards.admin_challenge_matches WHERE admin_id='00000000-0000-0000-0000-000000000006' AND state='settled' AND winner='admin'),'all four wins retained for ranking');
-- Seven dates with wins AND losses generate precisely 1+1+3 pip. No duplicate prizes on sync.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,settled_at)
SELECT gen_random_uuid(),rewards.ac_day()-n,format('00000000-0000-0000-0000-%s',lpad(k::text,12,'0'))::uuid,'00000000-0000-0000-0000-000000000003',1,'daily_win',4,'Fixture','Rules','Member','fixture_'||k,'Admin 3','fixture_3','settled',CASE WHEN k=9 THEN 'member' ELSE 'admin' END,now() FROM generate_series(1,7) n CROSS JOIN generate_series(9,10) k;
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000003','admin');
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000003','admin');
SELECT public.ac_assert((SELECT count(*)=3 AND sum(pip)=5 FROM rewards.admin_challenge_prizes WHERE player_id='00000000-0000-0000-0000-000000000003' AND role='admin'),'admin 3/5/7 tiers cumulative exactly 5');
-- A missing date resets the admin streak; winning today's date is still only one day.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,settled_at)
SELECT gen_random_uuid(),rewards.ac_day()-n,'00000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000011',1,'daily_win',11,'Fixture','Rules','Member','fixture_8','Admin 11','fixture_11','settled','admin',now() FROM unnest(ARRAY[3,1]) n;
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000011','admin');
SELECT public.ac_assert((SELECT length=1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000011' AND role='admin'),'gap resets winning streak');

-- Monthly award: older closed fixture month, two wins, never a real payment.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,winner,settled_at)
SELECT gen_random_uuid(),(date_trunc('month',rewards.ac_day())-interval '2 months')::date+n,'00000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000011',1,'daily_win',11,'Fixture','Rules','Member 9','fixture_9','Admin 11','fixture_11','settled','admin',now() FROM generate_series(1,2) n;
SELECT set_config('fixture.month',(date_trunc('month',rewards.ac_day())-interval '2 months')::date::text,false);
SET ROLE authenticated; SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_monthly(current_setting('fixture.month')::date,'fixture_11','fixture monthly winner');
RESET ROLE;
SELECT public.ac_assert((SELECT count(*)=1 AND sum(pip)=10 FROM rewards.admin_challenge_prizes WHERE kind='monthly' AND player_id='00000000-0000-0000-0000-000000000011'),'monthly winner receives 10 pip entitlement');
SET ROLE authenticated; SELECT public.fixture_actor(8);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_monthly(current_setting('fixture.month')::date,'fixture_11','duplicate');RAISE EXCEPTION 'duplicate monthly accepted';EXCEPTION WHEN unique_violation THEN NULL;END;END$$;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_owner_config(true,'every_win',10);RAISE EXCEPTION 'legacy scoring accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_config' THEN RAISE;END IF;END;END$$;
RESET ROLE;

SET ROLE authenticated;SELECT public.fixture_actor(8);SELECT public.rewards_challenge_owner_config(false,'daily_win',10);RESET ROLE;

SET ROLE p08_ir_service; SELECT public.fixture_actor(8);
SELECT public.ac_assert((private.telegram_center_challenge_source('challenge_daily') #>>'{challenge,played}')::int=4,'Telegram final results');
SELECT public.fixture_actor(1);
DO $$BEGIN BEGIN PERFORM private.telegram_center_challenge_source('challenge_daily');RAISE EXCEPTION 'Telegram unauthorized';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
RESET ROLE;
-- Assigned admin directly finalizes reserved and previously submitted same-day results.
SELECT admin_id AS match5admin FROM rewards.admin_challenge_matches WHERE id=:'match5' \gset
SELECT set_config('fixture.direct',:'match5',false);
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub',:'match5admin',false);
SELECT public.ac_assert(public.rewards_challenge_action(:'match5','submit','member','3-1')='settled','assigned admin direct finalization');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.direct')::uuid,'submit','admin','3-0');RAISE EXCEPTION 'duplicate assigned submit accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$$;
RESET ROLE;
SELECT public.ac_assert((SELECT available=5 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000005'),'assigned admin awards member once');
SELECT id AS pending,admin_id AS pendingadmin FROM rewards.admin_challenge_matches WHERE member_id='00000000-0000-0000-0000-000000000004' AND day=rewards.ac_day() AND state='reserved' \gset
UPDATE rewards.admin_challenge_matches SET state='submitted',winner='member',score='3-1',submitted_at=clock_timestamp() WHERE id=:'pending';
SELECT public.ac_assert((SELECT award_tx IS NULL FROM rewards.admin_challenge_matches WHERE id=:'pending'),'old pending has no automatic award');
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub',:'pendingadmin',false);
SELECT public.ac_assert(public.rewards_challenge_action(:'pending','submit','member','3-1')='settled','assigned admin finalizes legacy same-day pending');
RESET ROLE;
SELECT public.ac_assert((SELECT award_tx IS NOT NULL FROM rewards.admin_challenge_matches WHERE id=:'pending'),'legacy pending now awarded');
-- R124 applies after the full R123 regression fixture.
\ir ../supabase/migrations/20261229230000_admin_challenge_late_result.sql
INSERT INTO rewards.fixture_profiles SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'Fixture '||i,'fixture_'||i FROM generate_series(12,16) i;
INSERT INTO rewards.players SELECT id,'active',id FROM rewards.fixture_profiles WHERE plato_id IN ('fixture_12','fixture_13','fixture_14','fixture_15','fixture_16');
INSERT INTO rewards.wallets(player_id,lifetime_earned,available,reserved,spent) SELECT id,10,10,0,0 FROM rewards.fixture_profiles WHERE plato_id IN ('fixture_12','fixture_13','fixture_14','fixture_15','fixture_16');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$ SELECT (rewards.ac_day()::timestamp+interval '1 hour 59 minutes') AT TIME ZONE 'Asia/Tehran' $$;
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,started_at,created_at)
SELECT gen_random_uuid(),rewards.ac_day()-1,format('00000000-0000-0000-0000-%s',lpad(n::text,12,'0'))::uuid,'00000000-0000-0000-0000-000000000003',1,'daily_win',4,'Fixture','Rules','Member','fixture_'||n,'Admin 3','fixture_3',CASE WHEN n=13 THEN 'reserved' ELSE 'started' END,CASE WHEN n<>13 THEN ((rewards.ac_day()-1)::timestamp+interval '23 hours 50 minutes') AT TIME ZONE 'Asia/Tehran' END,((rewards.ac_day()-1)::timestamp+interval '23 hours') AT TIME ZONE 'Asia/Tehran' FROM generate_series(12,16) n;
SELECT id AS grace_admin FROM rewards.admin_challenge_matches WHERE member_plato='fixture_12' \gset
SELECT id AS grace_operator FROM rewards.admin_challenge_matches WHERE member_plato='fixture_14' \gset
SELECT id AS grace_expiry FROM rewards.admin_challenge_matches WHERE member_plato='fixture_15' \gset
SELECT public.ac_assert((SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE id=:'grace_admin'),'previous day started is open at 01:59 Tehran');
SELECT rewards.ac_expire();
SELECT public.ac_assert((SELECT state='expired' FROM rewards.admin_challenge_matches WHERE member_plato='fixture_13'),'unstarted game expires at midnight');
SELECT public.ac_assert((SELECT state='started' FROM rewards.admin_challenge_matches WHERE id=:'grace_admin'),'expiration preserves grace');
SELECT set_config('fixture.grace',:'grace_admin',false);
SET ROLE authenticated; SELECT public.fixture_actor(12);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.grace')::uuid,'submit','member','3-1');RAISE EXCEPTION 'member submit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(3);
SELECT public.ac_assert(public.rewards_challenge_action(:'grace_admin','submit','member','3-1')='settled','assigned admin can finalize previous day before 02');
SELECT public.fixture_actor(8);
SELECT public.rewards_challenge_owner_result_grant('fixture_6');
SELECT public.fixture_actor(6);
SELECT public.ac_assert(EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_challenge_results_state((now() AT TIME ZONE 'Asia/Tehran')::date-1,0,'awaiting')->'matches') j WHERE j->>'id'=:'grace_operator' AND (j->>'can_submit')::boolean),'delegate sees previous day in awaiting filter');
SELECT public.ac_assert(public.rewards_challenge_results_submit(:'grace_operator','member','3-1')='settled','delegate can finalize previous day without confirmation');
RESET ROLE;
SELECT public.ac_assert((SELECT count(*)=2 FROM rewards.activity_events WHERE player_id IN ('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000014') AND activity_date=rewards.ac_day()-1 AND event_type='challenge_award'),'both awards use original day');
SELECT public.ac_assert((SELECT count(*)=2 FROM rewards.wallets WHERE player_id IN ('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000014') AND available=15),'both members receive exactly 5');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$ SELECT (rewards.ac_day()::timestamp+interval '2 hours') AT TIME ZONE 'Asia/Tehran' $$;
SELECT public.ac_assert(NOT (SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE id=:'grace_expiry'),'cutoff exact 02:00');
SELECT rewards.ac_expire();
SELECT rewards.ac_streak('00000000-0000-0000-0000-000000000015','member');
SELECT public.ac_assert((SELECT state='expired' FROM rewards.admin_challenge_matches WHERE id=:'grace_expiry'),'started expires at cutoff');
SELECT set_config('fixture.expiry',:'grace_expiry',false);
SET ROLE authenticated; SELECT public.fixture_actor(6);
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_results_submit(current_setting('fixture.expiry')::uuid,'member','3-1');RAISE EXCEPTION 'delegate after cutoff accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$$;
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.expiry')::uuid,'late_resolve','member','3-1','fixture');RAISE EXCEPTION 'delegate owner override accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$$;
SELECT public.fixture_actor(8);
SELECT public.ac_assert(public.rewards_challenge_action(:'grace_expiry','late_resolve','member','3-1','fixture started before midnight')='settled','owner resolves eligible expired game');
DO $$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.expiry')::uuid,'late_resolve','member','3-1','duplicate');RAISE EXCEPTION 'duplicate recovery accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$$;
RESET ROLE;
SELECT public.ac_assert((SELECT length=1 AND last_day=rewards.ac_day()-1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000015' AND role='member'),'owner late recovery replays original day streak');
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000015'),'owner award only once');
SELECT public.ac_assert(NOT has_function_privilege('authenticated','rewards.ac_result_now()','EXECUTE'),'clock helper inaccessible');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$ SELECT now() $$;
\ir ../ops/rewards/admin-challenge-late-result-rollback.sql
SELECT public.ac_assert(to_regprocedure('rewards.ac_result_now()') IS NULL,'rollback removes helper');
\ir ../supabase/migrations/20261229230000_admin_challenge_late_result.sql
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000015'),'rollback/reapply preserves settled points');
SELECT 'R124_LATE_RESULT_DB_PASS';


-- R136: reservation-only and legacy-expired grace; no state rewrite or fake start.
\ir ../supabase/migrations/20261230212000_admin_challenge_reservation_grace.sql
INSERT INTO rewards.fixture_profiles SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'Fixture '||i,'fixture_'||i FROM generate_series(17,24) i;
INSERT INTO rewards.players SELECT id,'active',id FROM rewards.fixture_profiles WHERE plato_id IN ('fixture_17','fixture_18','fixture_19','fixture_20','fixture_21','fixture_22','fixture_23','fixture_24');
INSERT INTO rewards.wallets(player_id,lifetime_earned,available,reserved,spent) SELECT id,10,10,0,0 FROM rewards.fixture_profiles WHERE plato_id IN ('fixture_17','fixture_18','fixture_19','fixture_20','fixture_21','fixture_22','fixture_23','fixture_24');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $r136$ SELECT (rewards.ac_day()::timestamp+interval '1 hour 59 minutes') AT TIME ZONE 'Asia/Tehran' $r136$;
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state,created_at)
SELECT gen_random_uuid(),rewards.ac_day()-CASE WHEN n=20 THEN 2 ELSE 1 END,format('00000000-0000-0000-0000-%s',lpad(n::text,12,'0'))::uuid,'00000000-0000-0000-0000-000000000021',1,'daily_win',4,'Fixture','Rules','Member','fixture_'||n,'Admin 21','fixture_21',CASE WHEN n IN (18,20,22) THEN 'expired' WHEN n=24 THEN 'void' ELSE 'reserved' END,((rewards.ac_day()-CASE WHEN n=20 THEN 2 ELSE 1 END)::timestamp+interval '23 hours') AT TIME ZONE 'Asia/Tehran' FROM generate_series(17,24) n WHERE n<>21;
SELECT id AS grace_reserved FROM rewards.admin_challenge_matches WHERE member_plato='fixture_17' \gset
SELECT id AS grace_legacy FROM rewards.admin_challenge_matches WHERE member_plato='fixture_18' \gset
SELECT id AS grace_cut FROM rewards.admin_challenge_matches WHERE member_plato='fixture_19' \gset
SELECT id AS grace_replay FROM rewards.admin_challenge_matches WHERE member_plato='fixture_22' \gset
SELECT public.ac_assert((SELECT rewards.ac_result_open(m) AND (rewards.ac_match_json(m)->>'state')='reserved' FROM rewards.admin_challenge_matches m WHERE id=:'grace_legacy'),'legacy expired reservation visible in grace, no fabricated start');
SELECT public.ac_assert((SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE id=:'grace_reserved'),'unstarted reservation open at 01:59');
SELECT public.ac_assert(NOT (SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE member_plato='fixture_20'),'older expired denied');
SELECT public.ac_assert(NOT (SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE member_plato='fixture_24'),'void denied');
SELECT rewards.ac_expire();
SELECT public.ac_assert((SELECT state='reserved' FROM rewards.admin_challenge_matches WHERE id=:'grace_reserved'),'expiry preserves unstarted grace');
SELECT set_config('fixture.grace_reserved',:'grace_reserved',false);
SET ROLE authenticated; SELECT public.fixture_actor(17);
DO $r136$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.grace_reserved')::uuid,'submit','member','3-1');RAISE EXCEPTION 'member submit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;END$r136$;
SELECT public.fixture_actor(21);
SELECT public.ac_assert(public.rewards_challenge_action(:'grace_reserved','submit','member','3-1')='settled','assigned admin can submit without start');
DO $r136$BEGIN BEGIN PERFORM public.rewards_challenge_action(current_setting('fixture.grace_reserved')::uuid,'submit','member','3-1');RAISE EXCEPTION 'duplicate accepted';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'invalid_state' THEN RAISE;END IF;END;END$r136$;
SELECT public.fixture_actor(6);
SELECT public.ac_assert(EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_challenge_results_state((now() AT TIME ZONE 'Asia/Tehran')::date-1,0,'awaiting')->'matches') j WHERE j->>'id'=:'grace_legacy' AND j->>'state'='reserved' AND (j->>'can_submit')::boolean),'delegate sees legacy expired reservation as awaiting');
SELECT public.ac_assert(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_challenge_results_state((now() AT TIME ZONE 'Asia/Tehran')::date-1,0,'other')->'matches') j WHERE j->>'id'=:'grace_legacy'),'legacy grace not other');
SELECT public.ac_assert(public.rewards_challenge_results_submit(:'grace_legacy','member','3-1')='settled','delegate can finalize legacy expired reservation');
RESET ROLE;
SELECT public.ac_assert((SELECT count(*)=2 FROM rewards.activity_events WHERE player_id IN ('00000000-0000-0000-0000-000000000017','00000000-0000-0000-0000-000000000018') AND activity_date=rewards.ac_day()-1 AND event_type='challenge_award'),'both awards original day');
SELECT public.ac_assert((SELECT count(*)=2 FROM rewards.admin_challenge_matches WHERE id IN (:'grace_reserved',:'grace_legacy') AND state='settled' AND started_at IS NULL),'no fake start timestamps');
INSERT INTO rewards.admin_challenge_streaks(player_id,role,last_day,cycle_start,length,best) VALUES('00000000-0000-0000-0000-000000000021','admin',rewards.ac_day()-1,NULL,0,0) ON CONFLICT(player_id,role) DO UPDATE SET last_day=excluded.last_day,cycle_start=NULL,length=0,best=0;
SET ROLE authenticated; SELECT public.fixture_actor(21);
SELECT public.ac_assert(public.rewards_challenge_action(:'grace_replay','submit','admin','1-3')='settled','late admin win replays prematurely advanced streak');
RESET ROLE;
SELECT public.ac_assert((SELECT length=1 AND last_day=rewards.ac_day()-1 FROM rewards.admin_challenge_streaks WHERE player_id='00000000-0000-0000-0000-000000000021' AND role='admin'),'admin streak corrected');
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000021'),'admin once-only award');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $r136$ SELECT (rewards.ac_day()::timestamp+interval '2 hours') AT TIME ZONE 'Asia/Tehran' $r136$;
SELECT public.ac_assert(NOT (SELECT rewards.ac_result_open(m) FROM rewards.admin_challenge_matches m WHERE id=:'grace_cut'),'reservation closes exactly at 02:00');
SELECT rewards.ac_expire();
SELECT public.ac_assert((SELECT state='expired' AND NOT rewards.ac_owner_late_recoverable(m) FROM rewards.admin_challenge_matches m WHERE id=:'grace_cut'),'unstarted after cutoff not owner-recoverable under existing rule');
\ir ../ops/rewards/admin-challenge-reservation-grace-rollback.sql
SELECT public.ac_assert((SELECT state='settled' AND started_at IS NULL FROM rewards.admin_challenge_matches WHERE id=:'grace_legacy'),'rollback preserves settled match');
\ir ../supabase/migrations/20261230212000_admin_challenge_reservation_grace.sql
SELECT public.ac_assert((SELECT available=15 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000021'),'rollback/reapply preserves once-only award');
CREATE OR REPLACE FUNCTION rewards.ac_result_now() RETURNS timestamptz LANGUAGE sql STABLE SET search_path='pg_catalog' AS $r136$ SELECT now() $r136$;
SELECT 'R136_RESERVATION_GRACE_DB_PASS';


-- Balanced wheel selection: isolated synthetic players, no production data.
CREATE TEMP TABLE wheel_before AS SELECT
  (SELECT md5(string_agg(to_jsonb(m)::text,'|' ORDER BY id)) FROM rewards.admin_challenge_matches m) AS matches,
  (SELECT md5(string_agg(to_jsonb(w)::text,'|' ORDER BY player_id)) FROM rewards.wallets w) AS wallets,
  (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid='public.rewards_challenge_spin(uuid,integer)'::regprocedure) AS old_definition,
  (SELECT proacl::text FROM pg_proc WHERE oid='public.rewards_challenge_spin(uuid,integer)'::regprocedure) AS acl;
\ir ../supabase/migrations/20270101202800_admin_challenge_balanced_random.sql
SELECT public.ac_assert((SELECT proacl::text=(SELECT acl FROM wheel_before) AND prosecdef FROM pg_proc WHERE oid='public.rewards_challenge_spin(uuid,integer)'::regprocedure),'spin privileges unchanged');
SELECT public.ac_assert(NOT has_function_privilege('anon','public.rewards_challenge_spin(uuid,integer)','EXECUTE') AND has_function_privilege('authenticated','public.rewards_challenge_spin(uuid,integer)','EXECUTE'),'spin remains authenticated only');
SELECT public.ac_assert((SELECT md5(string_agg(to_jsonb(m)::text,'|' ORDER BY id)) FROM rewards.admin_challenge_matches m)=(SELECT matches FROM wheel_before),'migration preserves matches');
SELECT public.ac_assert((SELECT md5(string_agg(to_jsonb(w)::text,'|' ORDER BY player_id)) FROM rewards.wallets w)=(SELECT wallets FROM wheel_before),'migration preserves wallets');
BEGIN;
UPDATE rewards.admin_challenge_settings SET enabled=true,admin_win_mode='daily_win' WHERE id;
UPDATE rewards.system_settings SET mode='active' WHERE id=1;
INSERT INTO rewards.fixture_profiles SELECT ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'Wheel fixture '||i,'fixture_'||i FROM generate_series(101,140) i;
INSERT INTO rewards.players SELECT id,'active',id FROM rewards.fixture_profiles WHERE plato_id IN (SELECT 'fixture_'||n FROM generate_series(101,140) n);
INSERT INTO rewards.wallets(player_id,lifetime_earned,available,reserved,spent) SELECT id,10,10,0,0 FROM rewards.fixture_profiles WHERE plato_id IN (SELECT 'fixture_'||n FROM generate_series(101,140) n);
UPDATE rewards.admin_challenge_admins SET enabled=false;
INSERT INTO rewards.admin_challenge_admins(player_id,slot,capacity,enabled,games) VALUES
 ('00000000-0000-0000-0000-000000000101',101,10,true,'[{"name":"Tank","rules":"Tank rules"},{"name":"Domino","rules":"Domino rules"}]'),
 ('00000000-0000-0000-0000-000000000102',102,10,true,'[{"name":"Tank","rules":"Other Tank rules"},{"name":"Football","rules":"Football rules"}]'),
 ('00000000-0000-0000-0000-000000000103',103,10,true,'[{"name":"Tank","rules":"Third Tank rules"}]');
-- Yesterday A/Tank: only B/Football allows both changes.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state)
VALUES(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000111','00000000-0000-0000-0000-000000000101',1,'daily_win',101,'Tank','Tank rules','Fixture 111','fixture_111','Fixture 101','fixture_101','expired');
SET ROLE authenticated; SELECT public.fixture_actor(111);
SELECT public.rewards_challenge_spin('21000000-0000-0000-0000-000000000111',1) balanced_first \gset
SELECT public.ac_assert(public.rewards_challenge_spin('21000000-0000-0000-0000-000000000111',1)=:'balanced_first'::uuid,'retry remains idempotent');
RESET ROLE;
SELECT public.ac_assert((SELECT slot=102 AND game='Football' AND rules='Football rules' FROM rewards.admin_challenge_matches WHERE id=:'balanced_first'),'different admin AND game preferred');
-- Only A available, history repeats: do not prohibit free spin.
UPDATE rewards.admin_challenge_admins SET enabled=(slot=101) WHERE slot BETWEEN 101 AND 103;
UPDATE rewards.admin_challenge_admins SET games='[{"name":"Tank","rules":"Tank rules"}]' WHERE slot=101;
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,state)
VALUES(gen_random_uuid(),rewards.ac_day()-1,'00000000-0000-0000-0000-000000000112','00000000-0000-0000-0000-000000000101',1,'daily_win',101,'Tank','Tank rules','Fixture 112','fixture_112','Fixture 101','fixture_101','expired');
SET ROLE authenticated; SELECT public.fixture_actor(112);
SELECT public.rewards_challenge_spin('21000000-0000-0000-0000-000000000112',1) fallback_first \gset
DO $balanced$BEGIN BEGIN PERFORM public.rewards_challenge_spin(gen_random_uuid(),2);RAISE EXCEPTION 'reroll accepted without distinct admin';EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'no_capacity' THEN RAISE;END IF;END;END$balanced$;
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=10,'failed reroll costs zero');
RESET ROLE;
SELECT public.ac_assert((SELECT slot=101 AND game='Tank' AND state='reserved' FROM rewards.admin_challenge_matches WHERE id=:'fallback_first'),'fallback keeps valid repeat and original reservation');
UPDATE rewards.admin_challenge_admins SET enabled=true WHERE slot=102;
SET ROLE authenticated; SELECT public.fixture_actor(112);
SELECT public.rewards_challenge_spin('22000000-0000-0000-0000-000000000112',2) balanced_reroll \gset
SELECT public.ac_assert(public.rewards_challenge_spin('22000000-0000-0000-0000-000000000112',2)=:'balanced_reroll'::uuid,'reroll retry idempotent');
SELECT public.ac_assert((public.rewards_challenge_state()->>'available')::int=8,'successful reroll charges exactly 2');
RESET ROLE;
SELECT public.ac_assert((SELECT slot=102 AND game='Football' FROM rewards.admin_challenge_matches WHERE id=:'balanced_reroll'),'reroll changes game if possible');
SELECT public.ac_assert((SELECT state='rerolled' FROM rewards.admin_challenge_matches WHERE id=:'fallback_first'),'old reservation released exactly once');
-- When alternative admin has only the same game, permit the legal reroll.
UPDATE rewards.admin_challenge_admins SET enabled=false WHERE slot=102;
SET ROLE authenticated; SELECT public.fixture_actor(113);
SELECT public.rewards_challenge_spin('21000000-0000-0000-0000-000000000113',1) reroll_same_first \gset
RESET ROLE;
UPDATE rewards.admin_challenge_admins SET enabled=true,games='[{"name":"Tank","rules":"Other Tank rules"}]' WHERE slot=102;
SET ROLE authenticated; SELECT public.fixture_actor(113);
SELECT public.rewards_challenge_spin('22000000-0000-0000-0000-000000000113',2) reroll_same_fallback \gset
RESET ROLE;
SELECT public.ac_assert((SELECT slot=102 AND game='Tank' FROM rewards.admin_challenge_matches WHERE id=:'reroll_same_fallback'),'same game fallback still excludes current admin');
-- Repeated dry trials with subtransaction rollback prove weighting and no pair-count bias.
-- Reset ONLY the synthetic allocations, retaining their transaction history until fixture rollback.
UPDATE rewards.admin_challenge_matches SET state='void' WHERE day=rewards.ac_day() AND slot BETWEEN 101 AND 103 AND state='reserved';
UPDATE rewards.admin_challenge_admins SET games='[{"name":"Tank","rules":"Tank rules"}]' WHERE slot=101;
UPDATE rewards.admin_challenge_admins SET games='[{"name":"Tank","rules":"Other Tank rules"},{"name":"Football","rules":"Football rules"},{"name":"Domino","rules":"Domino rules"}]' WHERE slot=102;
SELECT public.fixture_actor(140);
DO $wheel$
DECLARE i int; mid uuid; picked int; a_count int:=0; b_count int:=0;
BEGIN
 PERFORM setseed(0.2718);
 FOR i IN 1..160 LOOP
   BEGIN
     mid:=public.rewards_challenge_spin(gen_random_uuid(),1);
     SELECT slot INTO picked FROM rewards.admin_challenge_matches WHERE id=mid;
     IF picked=101 THEN a_count:=a_count+1; ELSIF picked=102 THEN b_count:=b_count+1; ELSE RAISE EXCEPTION 'bad candidate'; END IF;
     RAISE EXCEPTION USING ERRCODE='P7777', MESSAGE='fixture sample rollback';
   EXCEPTION WHEN SQLSTATE 'P7777' THEN NULL;
   END;
 END LOOP;
 PERFORM public.ac_assert(a_count BETWEEN 48 AND 112 AND b_count BETWEEN 48 AND 112,'equal utilization approximately equal admin probability despite 1 vs 3 games');
 RAISE NOTICE 'equal utilization draws A=% B=%',a_count,b_count;
END $wheel$;
-- A 9/10 reserved, B 0/10: lower-loaded admin strongly preferred but random.
INSERT INTO rewards.admin_challenge_matches(token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato)
SELECT gen_random_uuid(),rewards.ac_day(),('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid,'00000000-0000-0000-0000-000000000101',1,'daily_win',101,'Tank','Tank rules','Fixture '||i,'fixture_'||i,'Fixture 101','fixture_101' FROM generate_series(120,128) i;
DO $wheel$
DECLARE i int; mid uuid; picked int; a_count int:=0; b_count int:=0;
BEGIN
 PERFORM setseed(0.31415);
 FOR i IN 1..160 LOOP
   BEGIN
     mid:=public.rewards_challenge_spin(gen_random_uuid(),1);
     SELECT slot INTO picked FROM rewards.admin_challenge_matches WHERE id=mid;
     IF picked=101 THEN a_count:=a_count+1; ELSIF picked=102 THEN b_count:=b_count+1; ELSE RAISE EXCEPTION 'bad candidate'; END IF;
     RAISE EXCEPTION USING ERRCODE='P7777', MESSAGE='fixture sample rollback';
   EXCEPTION WHEN SQLSTATE 'P7777' THEN NULL;
   END;
 END LOOP;
 PERFORM public.ac_assert(b_count>=145,'low utilization preference: 0/10 vs 9/10');
 RAISE NOTICE 'loaded draws A=% B=%',a_count,b_count;
END $wheel$;
-- Full A cannot be picked even when history favors A.
UPDATE rewards.admin_challenge_admins SET capacity=9 WHERE slot=101;
SET ROLE authenticated; SELECT public.fixture_actor(140);
SELECT public.rewards_challenge_spin('21000000-0000-0000-0000-000000000140',1) full_a \gset
RESET ROLE;
SELECT public.ac_assert((SELECT slot=102 FROM rewards.admin_challenge_matches WHERE id=:'full_a'),'full capacity excluded');
ROLLBACK;
\ir ../ops/rewards/admin-challenge-balanced-random-rollback.sql
SELECT public.ac_assert((SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid='public.rewards_challenge_spin(uuid,integer)'::regprocedure) LIKE '%FROM rewards.ac_candidates(me,ex) ORDER BY random() LIMIT 1;%' AND (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid='public.rewards_challenge_spin(uuid,integer)'::regprocedure) NOT LIKE '%last_admin uuid%','rollback restores prior random selector');
SELECT public.ac_assert((SELECT md5(string_agg(to_jsonb(m)::text,'|' ORDER BY id)) FROM rewards.admin_challenge_matches m)=(SELECT matches FROM wheel_before),'rollback preserves matches');
SELECT public.ac_assert((SELECT md5(string_agg(to_jsonb(w)::text,'|' ORDER BY player_id)) FROM rewards.wallets w)=(SELECT wallets FROM wheel_before),'rollback preserves wallets');
\ir ../supabase/migrations/20270101202800_admin_challenge_balanced_random.sql
SELECT 'BALANCED_RANDOM_DB_PASS';

SELECT 'ADMIN_CHALLENGE_DB_PASS';

