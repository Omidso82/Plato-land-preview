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

BEGIN;
\i supabase/migrations/20261211081944_series4_third_place_scoring.sql
\i supabase/migrations/20261211105000_series4_knockout_revision_dependency_guard.sql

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
ROLLBACK;

DO $r140_rollback$
BEGIN
 IF position('baseline score RPC' in pg_get_functiondef('public.series4_owner_score_knockout_slots(text,integer,integer,integer)'::regprocedure))=0 THEN RAISE EXCEPTION 'score RPC rollback did not restore baseline'; END IF;
 IF position('baseline schedule RPC' in pg_get_functiondef('public.series4_owner_save_knockout_schedule(jsonb,integer)'::regprocedure))=0 THEN RAISE EXCEPTION 'schedule RPC rollback did not restore baseline'; END IF;
 IF (SELECT count(*) FROM public.plato_land_series4_knockout_scores)<>0 OR (SELECT count(*) FROM public.plato_land_series4_knockout_score_history)<>0 THEN RAISE EXCEPTION 'rollback left synthetic tournament scores'; END IF;
END $r140_rollback$;
SELECT 'R140 ephemeral PostgreSQL RPC, progression, authorization, edit, schedule, and rollback checks passed' AS result;

-- Isolated score-range hotfix acceptance, including both orientations.
BEGIN;
\i supabase/migrations/20261211081944_series4_third_place_scoring.sql
\i supabase/migrations/20261211105000_series4_knockout_revision_dependency_guard.sql
ALTER TABLE public.plato_land_series4_knockout_scores
 ADD CONSTRAINT plato_land_series4_knockout_scores_check CHECK (least(score_a,score_b) between 0 and 4 and greatest(score_a,score_b)=5);
\i supabase/migrations/20261215180000_series4_knockout_score_range.sql
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
DO $range$
DECLARE winner integer; loser integer; v integer:=0; next_v integer; a integer; b integer;
BEGIN
 FOR winner IN 5..7 LOOP
  FOR loser IN 0..4 LOOP
   FOR direction IN 1..2 LOOP
    a:=CASE WHEN direction=1 THEN winner ELSE loser END;
    b:=CASE WHEN direction=1 THEN loser ELSE winner END;
    -- Keep winner fixed while testing versioned revisions.
    IF direction=2 THEN CONTINUE; END IF;
    next_v:=public.series4_owner_score_knockout_slots('R16-8',a,b,v);
    IF next_v<>v+1 THEN RAISE EXCEPTION 'Version did not advance'; END IF;
    v:=next_v;
    -- Test the opposite direction on a separate match.
    next_v:=public.series4_owner_score_knockout_slots('R16-7',b,a,v-1);
    IF next_v<>v THEN RAISE EXCEPTION 'Reverse version did not advance'; END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 FOR a,b IN SELECT x,y FROM (VALUES (-1,5),(5,-1),(0,0),(4,4),(5,5),(6,5),(7,5),(8,4),(4,8),(0,4),(7,7),(NULL::integer,5),(5,NULL::integer)) t(x,y) LOOP
  BEGIN
   PERFORM public.series4_owner_score_knockout_slots('R16-8',a,b,v);
   RAISE EXCEPTION 'Invalid score unexpectedly accepted: %, %',a,b USING ERRCODE='XX000';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
   IF SQLERRM NOT LIKE 'Knockout winner must score%' THEN RAISE; END IF;
  END;
 END LOOP;
END $range$;
RESET ROLE;
DO $verify_range$
BEGIN
 IF (SELECT count(*) FROM public.plato_land_series4_knockout_score_history)<>30 THEN
  RAISE EXCEPTION 'Expected 30 versioned synthetic scores';
 END IF;
END $verify_range$;
ROLLBACK;

-- CM105: archive readiness must accept every legal knockout score and fail closed for bad/missing results.
BEGIN;
CREATE SCHEMA plato_temp_internal;
CREATE FUNCTION plato_temp_internal.series4_completion_preflight()
RETURNS jsonb LANGUAGE sql STABLE SET search_path = '' AS $$ SELECT '{}'::jsonb $$;
REVOKE ALL ON FUNCTION plato_temp_internal.series4_completion_preflight() FROM PUBLIC, anon, authenticated;
\i supabase/migrations/20261220211728_cm105_series4_archive_score_range.sql
INSERT INTO public.plato_land_series4_knockout_scores(match_id,score_a,score_b,version)
SELECT id, CASE WHEN id='R16-6' THEN 2 WHEN id='R16-8' THEN 6 WHEN id='R2-1' THEN 7 ELSE 5 END,
 CASE WHEN id='R16-6' THEN 6 WHEN id='R16-8' THEN 4 WHEN id='R2-1' THEN 4 ELSE 0 END, 1
FROM (
 SELECT 'R16-'||n AS id FROM generate_series(1,8) n
 UNION ALL SELECT 'R8-'||n FROM generate_series(1,4) n
 UNION ALL SELECT 'R4-'||n FROM generate_series(1,2) n
 UNION ALL SELECT 'R2-1'
 UNION ALL SELECT 'THIRD-1'
) ids;
DO $cm105$
DECLARE v jsonb;
BEGIN
 v:=plato_temp_internal.series4_completion_preflight();
 IF (v->>'ready_for_approval')::boolean IS DISTINCT FROM true OR (v->>'matched_knockout')::integer IS DISTINCT FROM 16 OR (v->>'expected_knockout')::integer IS DISTINCT FROM 16 THEN
  RAISE EXCEPTION 'CM105 complete legal 5/6/7 bracket rejected: %',v;
 END IF;
 IF has_function_privilege('anon','plato_temp_internal.series4_completion_preflight()','EXECUTE')
    OR has_function_privilege('authenticated','plato_temp_internal.series4_completion_preflight()','EXECUTE') THEN
  RAISE EXCEPTION 'CM105 private function execution widened';
 END IF;
 UPDATE public.plato_land_series4_knockout_scores SET score_a=8 WHERE match_id='R2-1';
 v:=plato_temp_internal.series4_completion_preflight();
 IF (v->>'ready_for_approval')::boolean IS DISTINCT FROM false OR (v->>'matched_knockout')::integer IS DISTINCT FROM 15 THEN
  RAISE EXCEPTION 'CM105 out-of-range score not blocked: %',v;
 END IF;
 UPDATE public.plato_land_series4_knockout_scores SET score_a=7 WHERE match_id='R2-1';
 DELETE FROM public.plato_land_series4_knockout_scores WHERE match_id='THIRD-1';
 v:=plato_temp_internal.series4_completion_preflight();
 IF (v->>'ready_for_approval')::boolean IS DISTINCT FROM false OR (v->>'matched_knockout')::integer IS DISTINCT FROM 15 THEN
  RAISE EXCEPTION 'CM105 missing placement result not blocked: %',v;
 END IF;
END $cm105$;
ROLLBACK;
SELECT 'CM105 archive completion, invalid/missing result, ACL and rollback checks passed' AS result;

-- CM106: public archive resolves official pre-draw slots, never non-public IDs.
BEGIN;
CREATE SCHEMA plato_temp_internal;
CREATE FUNCTION plato_temp_internal.public_archive_available(integer)
RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT current_setting('cm106.archive', true)='yes' AND $1=4 $$;
CREATE FUNCTION public.plato_temp_public_series4_archive()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT null::jsonb $$;
REVOKE ALL ON FUNCTION public.plato_temp_public_series4_archive() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.plato_temp_public_series4_archive() TO anon, authenticated, service_role;
ALTER TABLE public.plato_land_series4_group_match_results ADD COLUMN round_no integer DEFAULT 1;
UPDATE public.plato_land_series4_group_match_results SET player_a_plato_id='Player-'||player_a_plato_id,player_b_plato_id='Player-'||player_b_plato_id;
UPDATE public.plato_land_series4_knockout_draw
 SET bracket=jsonb_set(bracket,'{resolvedSlots}',(SELECT jsonb_object_agg(g||n,'Player-'||g||n) FROM unnest(ARRAY['A','B','C','D','E','F','G','H']) g CROSS JOIN generate_series(1,2) n));
\i supabase/migrations/20261220215830_cm106_series4_archive_resolved_slots.sql
SELECT set_config('cm106.archive','yes',true);
DO $cm106$
DECLARE v jsonb;
BEGIN
 v:=public.plato_temp_public_series4_archive();
 IF jsonb_array_length(v->'bracket'->'firstRound')<>8 OR EXISTS (
  SELECT 1 FROM jsonb_array_elements(v->'bracket'->'firstRound') item
  WHERE item->'a'->>'plato_id' IS NULL OR item->'b'->>'plato_id' IS NULL
    OR item->'a'->>'plato_id' NOT LIKE 'Player-%' OR item->'b'->>'plato_id' NOT LIKE 'Player-%'
 ) THEN RAISE EXCEPTION 'CM106 archive failed to resolve official IDs'; END IF;
 IF v->'bracket'->'firstRound'->0->'a'->>'plato_id' IS DISTINCT FROM 'Player-A1' THEN
  RAISE EXCEPTION 'CM106 swapped participant orientation';
 END IF;
 UPDATE public.plato_land_series4_knockout_draw SET bracket=jsonb_set(bracket,'{resolvedSlots,A1}','"not-public"'::jsonb);
 v:=public.plato_temp_public_series4_archive();
 IF v->'bracket'->'firstRound'->0->'a'->>'plato_id' IS NOT NULL THEN
  RAISE EXCEPTION 'CM106 exposed a non-public ID';
 END IF;
 UPDATE public.plato_land_series4_knockout_draw SET bracket=bracket-'mode';
 v:=public.plato_temp_public_series4_archive();
 IF v->'bracket'->'firstRound'->0->'a'->>'plato_id' IS DISTINCT FROM 'A1' THEN
  RAISE EXCEPTION 'CM106 changed legacy direct-ID draw';
 END IF;
 PERFORM set_config('cm106.archive','no',true);
 IF public.plato_temp_public_series4_archive() IS NOT NULL THEN RAISE EXCEPTION 'CM106 bypassed archive visibility'; END IF;
 IF NOT has_function_privilege('anon','public.plato_temp_public_series4_archive()','EXECUTE') OR NOT has_function_privilege('authenticated','public.plato_temp_public_series4_archive()','EXECUTE') THEN RAISE EXCEPTION 'CM106 changed allowed archive readers'; END IF;
END $cm106$;
ROLLBACK;
SELECT 'CM106 archive slot identity, orientation, privacy, visibility and legacy compatibility checks passed' AS result;
