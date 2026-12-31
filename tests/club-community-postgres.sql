\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA rewards;
CREATE SCHEMA private;
CREATE TABLE public.profiles(id uuid primary key,display_name text,plato_id text,avatar_url text,email text);
CREATE TABLE rewards.players(id uuid primary key,auth_user_id uuid,status text);
CREATE TABLE rewards.wallets(player_id uuid primary key,lifetime_earned bigint default 0,available bigint default 0,reserved bigint default 0,spent bigint default 0,updated_at timestamptz);
CREATE TABLE rewards.auth_account_projection(id uuid primary key,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz,created_at timestamptz);
CREATE TABLE rewards.identity_links(player_id uuid,auth_user_id uuid,normalized_id text,plato_id text,valid_from timestamptz,verified_at timestamptz,valid_until timestamptz);
CREATE TABLE rewards.scoring_rules(id uuid primary key default gen_random_uuid(),rule_key text unique,enabled boolean);
CREATE TABLE rewards.scoring_rule_versions(id uuid primary key default gen_random_uuid(),rule_id uuid,version integer,points bigint,frequency text,conditions jsonb,effective_from timestamptz,effective_until timestamptz);
CREATE TABLE rewards.activity_events(id uuid primary key default gen_random_uuid(),player_id uuid,event_type text,event_key text,occurred_at timestamptz,activity_date date,source_ref text,status text,unique(player_id,event_type,event_key));
CREATE TABLE rewards.point_transactions(id uuid primary key default gen_random_uuid(),player_id uuid,operation_key text unique,delta_earned bigint,delta_available bigint,delta_reserved bigint,delta_spent bigint,reason text,actor_id uuid,event_id uuid,rule_version_id uuid,created_at timestamptz default clock_timestamp());
CREATE TABLE rewards.cm113_event_details(event_id uuid primary key,player_id uuid,public_title text,public_note text);
CREATE TABLE rewards.late_event_reviews(event_id uuid,rejected_at timestamptz);
CREATE TABLE rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text,created_at timestamptz default now());
CREATE TABLE rewards.system_settings(id integer primary key,mode text);
INSERT INTO rewards.system_settings VALUES(1,'active');
CREATE TABLE public.tournaments(id uuid primary key,title text,game_type text,completed_at timestamptz,status text);
CREATE TABLE public.tournament_knockout_draws(tournament_id uuid,draw jsonb,revision integer,locked_at timestamptz);
CREATE TABLE private.p02_registration_config(tournament_id uuid,roster_locked_at timestamptz,rules jsonb);
CREATE TABLE private.p03_group_stage(tournament_id uuid,finalized boolean);
CREATE TABLE public.registrations(id uuid,tournament_id uuid,player_id uuid,status text,is_reserve boolean);
CREATE TABLE public.tournament_results(tournament_id uuid,player_id uuid,placement integer);
CREATE TABLE public.plato_land_series2_tournament_progression(tournament_key text PRIMARY KEY,progression jsonb,updated_at timestamptz);
INSERT INTO public.plato_land_series2_tournament_progression
SELECT 'series2',jsonb_build_object('status','groups_drawn','brackets',jsonb_object_agg(stage,matches)),now()-interval '20 days'
FROM (SELECT stage,jsonb_agg(jsonb_build_object('id',stage||i,'player1','fixture_1','player2','fixture_2','winner','fixture_1','score1',5,'score2',3,'result_history',jsonb_build_array(jsonb_build_object('winner','fixture_1','score1',5,'score2',3,'recorded_at','2026-11-15T20:12:22Z')))) matches
      FROM (VALUES ('round16',8),('quarter',4),('semi',2),('final',1),('third_place',1)) stages(stage,n) CROSS JOIN LATERAL generate_series(1,n) i GROUP BY stage) b;
CREATE TABLE public.plato_land_series3_public_knockout_results(stage_key text,player_a_plato_id text,player_b_plato_id text,score_a smallint,score_b smallint,result_status text,updated_at timestamptz);
CREATE TABLE public.plato_land_series4_knockout_scores(match_id text,version integer,score_a int,score_b int);
CREATE TABLE public.plato_land_series4_knockout_score_history(match_id text,version integer,score_a int,score_b int,saved_at timestamptz);
CREATE FUNCTION public.series4_public_features_status() RETURNS boolean LANGUAGE sql STABLE AS $$SELECT true$$;
CREATE FUNCTION public.plato_land_temp_series4_knockout_results() RETURNS TABLE(match_key text,stage text,plato_a text,plato_b text,points_a int,points_b int) LANGUAGE sql STABLE AS $$
 SELECT match_id,CASE WHEN match_id='fixture_final' THEN 'final' ELSE 'third_place' END,'fixture_2','fixture_3',score_a,score_b FROM public.plato_land_series4_knockout_scores$$;
INSERT INTO public.plato_land_series3_public_knockout_results VALUES('final','fixture_1','fixture_2',5,2,'completed',now()-interval '10 days'),('thirdPlace','fixture_3','fixture_4',5,1,'completed',now()-interval '10 days');
INSERT INTO public.plato_land_series4_knockout_scores VALUES('fixture_final',1,5,1),('fixture_third',1,1,5);
INSERT INTO public.plato_land_series4_knockout_score_history VALUES('fixture_final',1,5,1,now()-interval '1 day'),('fixture_third',1,1,5,now()-interval '1 day');
CREATE FUNCTION rewards.current_actor() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
CREATE FUNCTION public.current_user_role() RETURNS text LANGUAGE sql STABLE AS $$SELECT CASE WHEN rewards.current_actor()='00000000-0000-0000-0000-000000000004' THEN 'owner' ELSE 'user' END$$;
CREATE FUNCTION rewards.require_manager_permission(uuid,text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF public.current_user_role()<>'owner' THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF; END$$;
CREATE FUNCTION private.cm113_assert_owner() RETURNS uuid LANGUAGE plpgsql AS $$BEGIN PERFORM rewards.require_manager_permission(rewards.current_actor(),'rules.manage');RETURN rewards.current_actor();END$$;
CREATE FUNCTION rewards.report_mode_is_active() RETURNS boolean LANGUAGE sql AS $$SELECT mode='active' FROM rewards.system_settings WHERE id=1$$;
CREATE FUNCTION private.is_tournament_public(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT true$$;
CREATE FUNCTION private.cm128_complete_draw(jsonb,integer,jsonb,boolean) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT true$$;
CREATE FUNCTION private.cm130_official_podium(jsonb) RETURNS TABLE(rank_no integer,registration_id uuid) LANGUAGE sql STABLE AS $$SELECT 1,($1->>'winner')::uuid$$;
CREATE FUNCTION rewards.post_delta(p_player uuid,p_key text,p_earned bigint,p_available bigint,p_reserved bigint,p_spent bigint,p_reason text,p_actor uuid,p_event uuid,p_version uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE result_id uuid; BEGIN
 INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,reason,actor_id,event_id,rule_version_id)
 VALUES(p_player,p_key,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) RETURNING id INTO result_id;
 UPDATE rewards.wallets SET lifetime_earned=lifetime_earned+p_earned,available=available+p_available,reserved=reserved+p_reserved,spent=spent+p_spent,updated_at=now() WHERE player_id=p_player;
 RETURN result_id;
END$$;
INSERT INTO public.profiles SELECT ('00000000-0000-0000-0000-00000000000'||i)::uuid,'Fixture '||i,'fixture_'||i,NULL,'private@example.invalid' FROM generate_series(1,4) i;
UPDATE public.profiles SET avatar_url='plato-land/accounts/'||id||'/avatars/11111111-1111-1111-1111-111111111111.jpg' WHERE plato_id='fixture_2';
INSERT INTO rewards.players SELECT id,id,'active' FROM public.profiles;
INSERT INTO rewards.wallets(player_id) SELECT id FROM rewards.players;
INSERT INTO rewards.auth_account_projection SELECT id,now()-interval '1 month',null,null,now()-interval '1 month' FROM public.profiles;
INSERT INTO rewards.identity_links SELECT id,id,plato_id,plato_id,now()-interval '1 month',now()-interval '1 month',null FROM public.profiles;
INSERT INTO rewards.scoring_rules(rule_key,enabled) VALUES('daily_activity',true);
INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,conditions,effective_from) SELECT id,1,10,'daily','{}',now()-interval '1 year' FROM rewards.scoring_rules;
\ir ../supabase/migrations/20261226140000_club_referrals_profiles.sql
\ir ../supabase/migrations/20261231124000_club_owner_referral_progress.sql
\ir ../supabase/migrations/20261227075910_club_directory_sort_20261227.sql
CREATE FUNCTION public.fixture_assert(ok boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',msg; END IF; END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT public.fixture_assert((SELECT count(*)=4 FROM public.rewards_club_directory()),'directory');
SELECT public.fixture_assert(NOT (public.rewards_club_member_profile('fixture_2') ? 'email'),'no email');
SELECT public.fixture_assert(public.rewards_club_avatar_digest('fixture_2')=encode(sha256(convert_to('plato-land/accounts/00000000-0000-0000-0000-000000000002/avatars/11111111-1111-1111-1111-111111111111.jpg','UTF8')),'hex'),'only opaque photo digest');
SELECT public.fixture_assert(EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_club_member_profile('fixture_1')->'honors') h WHERE h->>'title'='سری سوم تخته‌نرد' AND h->>'placement'='1'),'verified Series 3 champion');
SELECT public.fixture_assert(EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_club_member_profile('fixture_1')->'honors') h WHERE h->>'title'='سری دوم تخته‌نرد' AND h->>'placement'='1'),'verified Series 2 champion');
SELECT public.fixture_assert((SELECT count(*)=6 FROM jsonb_object_keys(public.rewards_club_member_profile('fixture_2'))),'allowlisted profile keys');
DO $$BEGIN
 BEGIN PERFORM public.rewards_submit_referral('fixture_1'); RAISE EXCEPTION 'self unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid referred Plato ID' THEN RAISE; END IF; END;
 BEGIN PERFORM public.rewards_owner_referrals(); RAISE EXCEPTION 'owner unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM count(*) FROM rewards.referrals_cm154; RAISE EXCEPTION 'table unexpectedly readable'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT public.rewards_submit_referral('Fixture_2') AS referral \gset
SELECT public.fixture_assert(public.rewards_submit_referral('fixture_2')=:'referral'::uuid,'same referral idempotent');
RESET ROLE;
UPDATE public.plato_land_series2_tournament_progression SET progression=jsonb_set(progression,'{brackets,round16,0,result_history,0,score1}','4'::jsonb);
SET ROLE authenticated;
SELECT public.fixture_assert(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.rewards_club_member_profile('fixture_1')->'honors') h WHERE h->>'title'='سری دوم تخته‌نرد'),'incomplete or inconsistent S2 evidence withheld');
RESET ROLE;
UPDATE public.plato_land_series2_tournament_progression SET progression=jsonb_set(progression,'{brackets,round16,0,result_history,0,score1}','5'::jsonb);
UPDATE rewards.referrals_cm154 SET requested_at=now()-interval '12 days' WHERE id=:'referral';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert(public.rewards_owner_decide_referral(:'referral',true,'fixture owner confirmed')='approved','owner approves');
RESET ROLE;
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'no early award');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT streak_days=0 AND activity_points=0 AND NOT qualified AND award_points=0 FROM public.rewards_owner_referrals_progress() WHERE referral_id=:'referral'),'no progress yet');
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$BEGIN BEGIN PERFORM public.rewards_owner_referrals_progress(); RAISE EXCEPTION 'nonowner unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
RESET ROLE;
SELECT public.fixture_assert(NOT has_function_privilege('anon','public.rewards_owner_referrals_progress(integer)','EXECUTE') AND NOT has_function_privilege('service_role','public.rewards_owner_referrals_progress(integer)','EXECUTE'),'progress ACL');
-- Synthetic actual activity credits on consecutive days; gap after six days.
CREATE FUNCTION public.fixture_daily(p_days integer[]) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d integer;e uuid;v uuid;p uuid:='00000000-0000-0000-0000-000000000002';
BEGIN
 SELECT rv.id INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.rule_key='daily_activity';
 FOREACH d IN ARRAY p_days LOOP
 INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
 VALUES(p,'daily_activity','fixture_'||d,now()-make_interval(days=>d),(now() AT TIME ZONE 'Asia/Tehran')::date-d,'fixture','eligible') RETURNING id INTO e;
 PERFORM rewards.post_delta(p,'fixture_daily_'||d,10,10,0,0,'Daily activity award',null,e,v);
 END LOOP;
END$$;
SELECT public.fixture_daily(ARRAY[10,9,8,7,6,5]);
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'six days');
SELECT public.fixture_daily(ARRAY[3]);
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'gap');
SELECT public.fixture_daily(ARRAY[4]);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT streak_days=7 AND activity_points>=70 AND qualified AND award_points=0 FROM public.rewards_owner_referrals_progress() WHERE referral_id=:'referral'),'historical qualified window not yet credited');
RESET ROLE;
UPDATE rewards.system_settings SET mode='paused';
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'pause');
UPDATE rewards.system_settings SET mode='active';
SELECT public.fixture_assert(private.cm154_award_referrals()=1,'seven consecutive days');
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'no duplicate');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT state='credited' AND streak_days=7 AND award_points=80 FROM public.rewards_owner_referrals_progress() WHERE referral_id=:'referral'),'owner credited actual transaction');
RESET ROLE;
SELECT public.fixture_assert((SELECT lifetime_earned=80 AND available=80 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000001'),'exact 80');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT public.fixture_assert((SELECT state='credited' AND award_points=80 FROM public.rewards_my_referrals()),'own progress');
SELECT public.fixture_assert((SELECT earned=80 AND reason_key='referral_award' FROM public.rewards_my_history_v2()),'history label');
SELECT public.fixture_assert((public.rewards_club_member_profile('fixture_1')->>'points')::int=80,'profile total');
SELECT public.fixture_assert((public.rewards_club_member_profile('fixture_1')->'categories'->0->>'kind')='referral','profile category');
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
DO $$BEGIN BEGIN PERFORM public.rewards_submit_referral('fixture_2'); RAISE EXCEPTION 'duplicate unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Referral already attributed' THEN RAISE; END IF; END; END$$;
RESET ROLE;
SET ROLE anon;
DO $$BEGIN BEGIN PERFORM public.rewards_club_directory(); RAISE EXCEPTION 'anon unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
RESET ROLE;
SELECT 'CM154_SYNTHETIC_DB_PASS';

-- Add synthetic players only after all older tests so existing fixture counts remain stable.
INSERT INTO public.profiles(id,display_name,plato_id,avatar_url,email)
SELECT md5('sort-fixture-'||i)::uuid,CASE i WHEN 1 THEN 'پگاه' WHEN 2 THEN 'بهرام' WHEN 3 THEN 'یاس' WHEN 4 THEN 'الف' ELSE 'Alpha '||lpad(i::text,2,'0') END,'sort_'||lpad(i::text,2,'0'),null,'synthetic@example.invalid' FROM generate_series(1,24) i;
INSERT INTO rewards.players SELECT id,id,'active' FROM public.profiles WHERE plato_id LIKE 'sort_%';
INSERT INTO rewards.wallets(player_id,lifetime_earned) SELECT id,substring(plato_id from 6)::int FROM public.profiles WHERE plato_id LIKE 'sort_%';
INSERT INTO rewards.auth_account_projection SELECT id,now()-interval '1 month',null,null,now()-interval '1 month' FROM public.profiles WHERE plato_id LIKE 'sort_%';
INSERT INTO rewards.identity_links SELECT id,id,plato_id,plato_id,now()-interval '1 month',now()-interval '1 month',null FROM public.profiles WHERE plato_id LIKE 'sort_%';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT public.fixture_assert((SELECT plato_id='sort_24' FROM public.rewards_club_directory_sorted('sort_',0,'points_desc') LIMIT 1),'highest first across whole list');
SELECT public.fixture_assert((SELECT plato_id='sort_01' FROM public.rewards_club_directory_sorted('sort_',0,'points_asc') LIMIT 1),'lowest first');
SELECT public.fixture_assert((SELECT plato_id='sort_04' FROM public.rewards_club_directory_sorted('sort_',0,'name_asc') LIMIT 1),'Persian alphabetical first');
SELECT public.fixture_assert((SELECT plato_id='sort_24' FROM public.rewards_club_directory_sorted('sort_',0,'name_desc') LIMIT 1),'reverse alphabetical first');
SELECT public.fixture_assert((SELECT plato_id='sort_01' FROM public.rewards_club_directory_sorted('sort_',0,'id_asc') LIMIT 1),'ID alphabetical');
SELECT public.fixture_assert((SELECT count(*)=21 FROM public.rewards_club_directory_sorted('sort_',0,'points_desc')),'lookahead');
SELECT public.fixture_assert((SELECT count(*)=4 FROM public.rewards_club_directory_sorted('sort_',20,'points_desc')),'final page');
SELECT public.fixture_assert((SELECT plato_id='sort_04' FROM public.rewards_club_directory_sorted('sort_',20,'points_desc') LIMIT 1),'global ordering before offset');
SELECT public.fixture_assert((SELECT count(DISTINCT plato_id)=24 FROM ((SELECT plato_id FROM public.rewards_club_directory_sorted('sort_',0,'points_desc') LIMIT 20) UNION ALL SELECT plato_id FROM public.rewards_club_directory_sorted('sort_',20,'points_desc')) pages),'no duplicate or missing players across visible pages');
SELECT public.fixture_assert((SELECT count(*)=1 FROM public.rewards_club_directory_sorted('پگاه',0,'name_asc')),'Persian name search');
DO $$BEGIN BEGIN PERFORM public.rewards_club_directory_sorted('',0,'invalid'); RAISE EXCEPTION 'invalid sorting unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid sort' THEN RAISE; END IF; END; END$$;
SELECT set_config('request.jwt.claim.sub','',false);
DO $$BEGIN BEGIN PERFORM public.rewards_club_directory_sorted('',0,'points_desc'); RAISE EXCEPTION 'unverified unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
RESET ROLE;
SET ROLE anon;
DO $$BEGIN BEGIN PERFORM public.rewards_club_directory_sorted('',0,'points_desc'); RAISE EXCEPTION 'anon unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
RESET ROLE;
SELECT 'CLUB_DIRECTORY_SORT_DB_PASS';


-- CM154 late exception: explicit owner, same request cutoff, no retroactive or duplicate award.
\ir ../supabase/migrations/20261230133749_club_referrals_profiles_late_owner_exception.sql
INSERT INTO rewards.referrals_cm154(id,referrer_id,invited_normalized_id,requested_at)
VALUES('11111111-2222-3333-4444-555555555555','00000000-0000-0000-0000-000000000001','fixture_3',now()-interval '8 days');
CREATE FUNCTION public.fixture_late_daily(p_days integer[],p_backdated boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d integer;e uuid;v uuid;tx uuid;p uuid:='00000000-0000-0000-0000-000000000003';
BEGIN
 SELECT rv.id INTO v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id WHERE r.rule_key='daily_activity';
 FOREACH d IN ARRAY p_days LOOP
  INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
   VALUES(p,'daily_activity','late_fixture_'||d,now()-make_interval(days=>d),(now() AT TIME ZONE 'Asia/Tehran')::date-d,'fixture','eligible') RETURNING id INTO e;
  tx:=rewards.post_delta(p,'late_fixture_daily_'||d,10,10,0,0,'Daily activity award',null,e,v);
  IF p_backdated THEN UPDATE rewards.point_transactions SET created_at=now()-make_interval(days=>d) WHERE id=tx; END IF;
 END LOOP;
END$$;
SELECT public.fixture_late_daily(ARRAY[15,14,13,12,11,10,9],true);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$BEGIN BEGIN PERFORM public.rewards_owner_approve_late_referral('11111111-2222-3333-4444-555555555555','member attempt'); RAISE EXCEPTION 'nonowner unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
DO $$BEGIN BEGIN PERFORM public.rewards_owner_decide_referral('11111111-2222-3333-4444-555555555555',true,'normal'); RAISE EXCEPTION 'normal unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invited member already active before request' THEN RAISE; END IF; END; END$$;
DO $$BEGIN BEGIN PERFORM public.rewards_owner_approve_late_referral('11111111-2222-3333-4444-555555555555',''); RAISE EXCEPTION 'empty reason unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Decision reason required' THEN RAISE; END IF; END; END$$;
SELECT public.fixture_assert(public.rewards_owner_approve_late_referral('11111111-2222-3333-4444-555555555555','fixture owner verified actual group invitation')='approved','owner late explicit');
DO $$BEGIN BEGIN PERFORM public.rewards_owner_approve_late_referral('11111111-2222-3333-4444-555555555555','replay'); RAISE EXCEPTION 'repeat unexpectedly allowed'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Referral already decided' THEN RAISE; END IF; END; END$$;
RESET ROLE;
SELECT public.fixture_assert((SELECT count(*)=1 FROM rewards.audit_logs WHERE entity_id='11111111-2222-3333-4444-555555555555' AND action='referral.approved_late_exception'),'audited owner exception');
SELECT public.fixture_assert((SELECT requested_at < now()-interval '7 days' AND award_transaction_id IS NULL FROM rewards.referrals_cm154 WHERE id='11111111-2222-3333-4444-555555555555'),'request cutoff unchanged, no award at approval');
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'previous seven days excluded');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT streak_days=0 AND activity_points=0 AND NOT qualified FROM public.rewards_owner_referrals_progress() WHERE referral_id='11111111-2222-3333-4444-555555555555'),'old activity excluded');
RESET ROLE;
SELECT public.fixture_late_daily(ARRAY[6,5,4,3,2,1],false);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT streak_days=6 AND activity_points=60 AND NOT qualified AND award_points=0 FROM public.rewards_owner_referrals_progress() WHERE referral_id='11111111-2222-3333-4444-555555555555'),'six current days progress');
RESET ROLE;
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'six new days insufficient');
SELECT public.fixture_late_daily(ARRAY[0],false);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT streak_days=7 AND activity_points=70 AND qualified AND award_points=0 FROM public.rewards_owner_referrals_progress() WHERE referral_id='11111111-2222-3333-4444-555555555555'),'seven days ready');
RESET ROLE;
SELECT public.fixture_assert(private.cm154_award_referrals()=1,'seven new days award once');
SELECT public.fixture_assert(private.cm154_award_referrals()=0,'no duplicate award');
SELECT public.fixture_assert((SELECT available=160 FROM rewards.wallets WHERE player_id='00000000-0000-0000-0000-000000000001'),'second exact 80 once');
SET ROLE anon;
DO $$BEGIN BEGIN PERFORM public.rewards_owner_approve_late_referral('11111111-2222-3333-4444-555555555555','anon'); RAISE EXCEPTION 'anon unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END$$;
RESET ROLE;
SELECT 'CM154_LATE_REFERRAL_EXCEPTION_PASS';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
SELECT public.fixture_assert((SELECT state='credited' AND award_points=80 FROM public.rewards_owner_referrals_progress() WHERE referral_id='11111111-2222-3333-4444-555555555555'),'late progress credited');
RESET ROLE;
SELECT 'OWNER_REFERRAL_PROGRESS_PASS';
