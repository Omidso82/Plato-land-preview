-- Ephemeral Postgres 17 RPC acceptance and rollback harness.
-- No connection string or production Supabase endpoint is used.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
GRANT USAGE ON SCHEMA public,auth TO anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated,service_role;
CREATE TABLE public.user_roles(user_id uuid NOT NULL,role text NOT NULL);
CREATE FUNCTION public.series4_assert_registration_owner() RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.user_roles WHERE user_id=auth.uid() AND role IN ('owner','مالک کل')) THEN
  RAISE EXCEPTION 'Owner role required' USING ERRCODE='42501';
 END IF;
END $$;
CREATE TABLE public.plato_land_series4_seeding_draws(event_key text PRIMARY KEY,groups_snapshot jsonb NOT NULL);
CREATE TABLE public.plato_land_series4_group_match_results(
 match_id text PRIMARY KEY,event_key text NOT NULL,group_name text NOT NULL,match_no integer NOT NULL,
 player_a_plato_id text NOT NULL,player_b_plato_id text NOT NULL,result_status text NOT NULL,
 score_a integer,score_b integer,version integer NOT NULL
);
CREATE TABLE public.plato_land_series4_knockout_draw(singleton boolean PRIMARY KEY,bracket jsonb NOT NULL,group_versions jsonb NOT NULL);
CREATE TABLE public.plato_land_series4_knockout_scores(match_id text PRIMARY KEY,score_a integer NOT NULL,score_b integer NOT NULL,version integer NOT NULL);
CREATE TABLE public.plato_land_series4_knockout_score_history(match_id text NOT NULL,version integer NOT NULL,score_a integer NOT NULL,score_b integer NOT NULL,saved_by uuid);
CREATE TABLE public.plato_land_series4_knockout_schedule(singleton boolean PRIMARY KEY DEFAULT true,dates jsonb NOT NULL,version integer NOT NULL);
CREATE TABLE public.plato_land_league_series(series_number integer,league_code text,lifecycle_status text);
CREATE TABLE public.plato_land_series4_registration_settings(singleton boolean PRIMARY KEY,public_enabled boolean);
CREATE FUNCTION public.series4_current_qualifiers() RETURNS TABLE(group_name text,qualifier_position integer,plato_id text)
LANGUAGE sql STABLE AS $$ SELECT NULL::text,NULL::integer,NULL::text WHERE false $$;
CREATE FUNCTION public.series4_owner_score_knockout_slots(text,integer,integer,integer) RETURNS integer
LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'baseline score RPC'; END $$;
CREATE FUNCTION public.series4_owner_save_knockout_schedule(jsonb,integer) RETURNS integer
LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'baseline schedule RPC'; END $$;
REVOKE ALL ON FUNCTION public.series4_owner_score_knockout_slots(text,integer,integer,integer) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.series4_owner_save_knockout_schedule(jsonb,integer) FROM PUBLIC,anon,authenticated;

INSERT INTO public.user_roles VALUES
 ('10000000-0000-4000-8000-000000000001','owner'),
 ('10000000-0000-4000-8000-000000000002','player');
INSERT INTO public.plato_land_series4_seeding_draws VALUES ('series4','[]'::jsonb);
INSERT INTO public.plato_land_series4_group_match_results
SELECT 'G-'||g||'-'||n,'series4',g,n,g||'1',g||'2','completed',5,2,1
FROM unnest(ARRAY['A','B','C','D','E','F','G','H']) g,generate_series(1,6) n;
INSERT INTO public.plato_land_series4_knockout_draw
SELECT true,
 jsonb_build_object(
  'mode','pre_draw_slots',
  'resolvedSlots',jsonb_build_object('A1','A-1','A2','A-2','B1','B-1','B2','B-2','C1','C-1','C2','C-2','D1','D-1','D2','D-2','E1','E-1','E2','E-2','F1','F-1','F2','F-2','G1','G-1','G2','G-2','H1','H-1','H2','H-2'),
  'firstRound',jsonb_build_array(
   jsonb_build_object('id','R16-1','a',jsonb_build_object('group','A','rank',1,'plato_id','A1','label','نفر اول گروه A'),'b',jsonb_build_object('group','F','rank',2,'plato_id','F2','label','نفر دوم گروه F')),
   jsonb_build_object('id','R16-2','a',jsonb_build_object('group','B','rank',1,'plato_id','B1','label','نفر اول گروه B'),'b',jsonb_build_object('group','G','rank',2,'plato_id','G2','label','نفر دوم گروه G')),
   jsonb_build_object('id','R16-3','a',jsonb_build_object('group','C','rank',1,'plato_id','C1','label','نفر اول گروه C'),'b',jsonb_build_object('group','H','rank',2,'plato_id','H2','label','نفر دوم گروه H')),
   jsonb_build_object('id','R16-4','a',jsonb_build_object('group','D','rank',1,'plato_id','D1','label','نفر اول گروه D'),'b',jsonb_build_object('group','E','rank',2,'plato_id','E2','label','نفر دوم گروه E')),
   jsonb_build_object('id','R16-5','a',jsonb_build_object('group','E','rank',1,'plato_id','E1','label','نفر اول گروه E'),'b',jsonb_build_object('group','A','rank',2,'plato_id','A2','label','نفر دوم گروه A')),
   jsonb_build_object('id','R16-6','a',jsonb_build_object('group','F','rank',1,'plato_id','F1','label','نفر اول گروه F'),'b',jsonb_build_object('group','B','rank',2,'plato_id','B2','label','نفر دوم گروه B')),
   jsonb_build_object('id','R16-7','a',jsonb_build_object('group','G','rank',1,'plato_id','G1','label','نفر اول گروه G'),'b',jsonb_build_object('group','C','rank',2,'plato_id','C2','label','نفر دوم گروه C')),
   jsonb_build_object('id','R16-8','a',jsonb_build_object('group','H','rank',1,'plato_id','H1','label','نفر اول گروه H'),'b',jsonb_build_object('group','D','rank',2,'plato_id','D2','label','نفر دوم گروه D'))
  ),
  'laterRounds',jsonb_build_array(
   jsonb_build_array(jsonb_build_object('id','R8-1','fromA','R16-1','fromB','R16-2'),jsonb_build_object('id','R8-2','fromA','R16-3','fromB','R16-4'),jsonb_build_object('id','R8-3','fromA','R16-5','fromB','R16-6'),jsonb_build_object('id','R8-4','fromA','R16-7','fromB','R16-8')),
   jsonb_build_array(jsonb_build_object('id','R4-1','fromA','R8-1','fromB','R8-2'),jsonb_build_object('id','R4-2','fromA','R8-3','fromB','R8-4')),
   jsonb_build_array(jsonb_build_object('id','R2-1','fromA','R4-1','fromB','R4-2'))
  ),
  'thirdPlace',jsonb_build_object('id','THIRD-1','fromA','R4-1','fromB','R4-2')
 ),coalesce((SELECT jsonb_object_agg(match_id,version) FROM public.plato_land_series4_group_match_results WHERE event_key='series4'),'{}'::jsonb);
INSERT INTO public.plato_land_series4_knockout_schedule VALUES(true,'{}'::jsonb,0);

\i supabase/migrations/20261211081944_series4_third_place_scoring.sql
\i supabase/migrations/20261211105000_series4_knockout_revision_dependency_guard.sql
\i supabase/migrations/20261212143413_series4_knockout_extended_score_range.sql

-- Migration files own their transactions; isolate fixture calls in a fresh transaction.
BEGIN;

DO $$
BEGIN
 IF NOT has_function_privilege('anon','public.series4_owner_score_knockout_slots(text,integer,integer,integer)','EXECUTE') IS FALSE THEN RAISE EXCEPTION 'anon unexpectedly has score execute'; END IF;
 IF NOT has_function_privilege('anon','public.series4_owner_save_knockout_schedule(jsonb,integer)','EXECUTE') IS FALSE THEN RAISE EXCEPTION 'anon unexpectedly has schedule execute'; END IF;
 IF NOT has_function_privilege('authenticated','public.series4_owner_score_knockout_slots(text,integer,integer,integer)','EXECUTE') THEN RAISE EXCEPTION 'authenticated execute grant missing'; END IF;
 IF NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid='public.series4_owner_score_knockout_slots(text,integer,integer,integer)'::regprocedure) THEN RAISE EXCEPTION 'score RPC security attributes differ'; END IF;
END $$;

SET ROLE anon;
DO $$
BEGIN
 BEGIN PERFORM public.series4_owner_score_knockout_slots('R16-1',5,2,0);RAISE EXCEPTION 'guest score unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
DO $$
BEGIN
 BEGIN PERFORM public.series4_owner_score_knockout_slots('R16-1',5,2,0);RAISE EXCEPTION 'ordinary user score unexpectedly succeeded';
 EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
 BEGIN PERFORM public.series4_owner_save_knockout_schedule('{"R16":"2026-12-15"}'::jsonb,0);RAISE EXCEPTION 'ordinary user schedule unexpectedly succeeded';
 EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
END $$;
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
DO $$
BEGIN
 BEGIN PERFORM public.series4_owner_score_knockout_slots('R8-1',5,2,0);RAISE EXCEPTION 'R8 accepted before both R16 feeders were scored';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM='R8 accepted before both R16 feeders were scored' THEN RAISE; END IF; END;
END $$;
SELECT public.series4_owner_score_knockout_slots(id,a,b,0)
FROM (VALUES ('R16-1',5,2),('R16-2',5,2),('R16-3',5,2),('R16-4',5,2),('R16-5',5,2),('R16-6',5,2),('R16-7',5,2),('R16-8',5,2)) v(id,a,b);
DO $$
BEGIN
 BEGIN PERFORM public.series4_owner_score_knockout_slots('R16-1',5,2,0);RAISE EXCEPTION 'stale version unexpectedly accepted';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM='stale version unexpectedly accepted' THEN RAISE; END IF; END;
END $$;
SELECT public.series4_owner_score_knockout_slots('R16-1',5,1,1);
SELECT public.series4_owner_score_knockout_slots(id,a,b,0)
FROM (VALUES ('R8-1',5,2),('R8-2',2,5),('R8-3',5,2),('R8-4',5,1)) v(id,a,b);
DO $r140$
BEGIN
 BEGIN PERFORM public.series4_owner_score_knockout_slots('R16-1',2,5,2);RAISE EXCEPTION 'downstream winner change unexpectedly accepted';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM='downstream winner change unexpectedly accepted' THEN RAISE; END IF; END;
END $r140$;

SELECT public.series4_owner_score_knockout_slots(id,a,b,0)
FROM (VALUES ('R4-1',5,3),('R4-2',2,5)) v(id,a,b);
SELECT public.series4_owner_score_knockout_slots('R2-1',5,2,0);
SELECT public.series4_owner_score_knockout_slots('THIRD-1',2,5,0);
SELECT public.series4_owner_save_knockout_schedule('{"R16":"2026-12-15","R8":"2026-12-16","R4":"2026-12-17","THIRD":"2026-12-18","R2":"2026-12-18"}'::jsonb,0);
RESET ROLE;
DO $r140_verify$
DECLARE score_count integer;history_count integer;scheduled jsonb;
BEGIN
 SELECT count(*) INTO score_count FROM public.plato_land_series4_knockout_scores;
 SELECT count(*) INTO history_count FROM public.plato_land_series4_knockout_score_history WHERE match_id='R16-1';
 SELECT dates INTO scheduled FROM public.plato_land_series4_knockout_schedule WHERE singleton;
 IF score_count<>16 OR history_count<>2 THEN RAISE EXCEPTION 'Expected 16 knockout scores and two revisions of R16-1'; END IF;
 IF NOT (scheduled ?& ARRAY['R16','R8','R4','THIRD','R2']) THEN RAISE EXCEPTION 'All five schedule stages were not saved'; END IF;
 IF (SELECT score_a<=score_b FROM public.plato_land_series4_knockout_scores WHERE match_id='R2-1') THEN RAISE EXCEPTION 'Final champion direction mismatch'; END IF;
 IF (SELECT score_a>=score_b FROM public.plato_land_series4_knockout_scores WHERE match_id='THIRD-1') THEN RAISE EXCEPTION 'Third-place winner direction mismatch'; END IF;
END $r140_verify$;

-- Exercise all 30 legal directional score pairs through both RPC versions.
UPDATE public.plato_land_series4_knockout_draw
SET bracket=jsonb_set(bracket,'{firstRound}',bracket->'firstRound'||jsonb_build_array(
 jsonb_build_object('id','MATRIX-SLOTS','a','A1','b','B2'),
 jsonb_build_object('id','MATRIX-LEGACY','a','A1','b','B2')
));
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
DO $score_matrix$
DECLARE winner integer; loser integer; expected_version integer:=0; a integer; b integer;
BEGIN
 FOR winner IN 5..7 LOOP
  FOR loser IN 0..4 LOOP
   expected_version:=public.series4_owner_score_knockout_slots('MATRIX-SLOTS',winner,loser,expected_version);
   expected_version:=public.series4_owner_score_knockout_slots('MATRIX-SLOTS',loser,winner,expected_version);
  END LOOP;
 END LOOP;
 expected_version:=0;
 FOR winner IN 5..7 LOOP
  FOR loser IN 0..4 LOOP
   expected_version:=public.series4_owner_score_knockout('MATRIX-LEGACY',winner,loser,expected_version);
   expected_version:=public.series4_owner_score_knockout('MATRIX-LEGACY',loser,winner,expected_version);
  END LOOP;
 END LOOP;
 FOR a IN -1..8 LOOP
  FOR b IN -1..8 LOOP
   IF NOT ((a BETWEEN 5 AND 7 AND b BETWEEN 0 AND 4) OR (b BETWEEN 5 AND 7 AND a BETWEEN 0 AND 4)) THEN
    BEGIN PERFORM public.series4_owner_score_knockout_slots('MATRIX-SLOTS',a,b,expected_version);
      RAISE EXCEPTION 'slot RPC accepted invalid result %-%',a,b;
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
    BEGIN PERFORM public.series4_owner_score_knockout('MATRIX-LEGACY',a,b,expected_version);
      RAISE EXCEPTION 'legacy RPC accepted invalid result %-%',a,b;
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
   END IF;
  END LOOP;
 END LOOP;
END $score_matrix$;
RESET ROLE;

DO $constraint_matrix$
DECLARE a integer; b integer; score_rejected boolean; history_rejected boolean;
BEGIN
 FOR a IN -1..8 LOOP
  FOR b IN -1..8 LOOP
   IF NOT ((a BETWEEN 5 AND 7 AND b BETWEEN 0 AND 4) OR (b BETWEEN 5 AND 7 AND a BETWEEN 0 AND 4)) THEN
    score_rejected:=false; history_rejected:=false;
    BEGIN INSERT INTO public.plato_land_series4_knockout_scores VALUES('INVALID-'||a||'-'||b,a,b,1);
    EXCEPTION WHEN check_violation THEN score_rejected:=true; END;
    BEGIN INSERT INTO public.plato_land_series4_knockout_score_history VALUES('INVALID-'||a||'-'||b,1,a,b,'10000000-0000-4000-8000-000000000001');
    EXCEPTION WHEN check_violation THEN history_rejected:=true; END;
    IF NOT score_rejected OR NOT history_rejected THEN RAISE EXCEPTION 'a score/history table accepted invalid result %-%',a,b; END IF;
   END IF;
  END LOOP;
 END LOOP;
END $constraint_matrix$;
DELETE FROM public.plato_land_series4_knockout_score_history WHERE match_id IN ('MATRIX-SLOTS','MATRIX-LEGACY');
DELETE FROM public.plato_land_series4_knockout_scores WHERE match_id IN ('MATRIX-SLOTS','MATRIX-LEGACY');
ROLLBACK;

DO $r140_rollback$
BEGIN
 IF position('winner score of 5-7' in pg_get_functiondef('public.series4_owner_score_knockout_slots(text,integer,integer,integer)'::regprocedure))=0 THEN RAISE EXCEPTION 'slot score rule was not applied'; END IF;
 IF position('winner score of 5-7' in pg_get_functiondef('public.series4_owner_score_knockout(text,integer,integer,integer)'::regprocedure))=0 THEN RAISE EXCEPTION 'legacy score rule was not applied'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='series4_knockout_scores_valid_result') THEN RAISE EXCEPTION 'score table constraint missing'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conname='series4_knockout_score_history_valid_result') THEN RAISE EXCEPTION 'score history constraint missing'; END IF;
 IF (SELECT count(*) FROM public.plato_land_series4_knockout_scores)<>0 OR (SELECT count(*) FROM public.plato_land_series4_knockout_score_history)<>0 THEN RAISE EXCEPTION 'rollback left synthetic tournament scores'; END IF;
 IF (SELECT dates FROM public.plato_land_series4_knockout_schedule WHERE singleton)<>'{}'::jsonb THEN RAISE EXCEPTION 'rollback left a synthetic knockout schedule'; END IF;
END $r140_rollback$;
SELECT 'R02 ephemeral PostgreSQL RPC, all 30 legal scores per RPC, invalid inputs, constraints, progression, authorization, schedule, and fixture rollback checks passed' AS result;
