\set ON_ERROR_STOP on
-- Disposable PostgreSQL database only. Every row below is synthetic.
DO $roles$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE public.plato_land_temp_player_id_history(
 id uuid PRIMARY KEY,player_id uuid NOT NULL,plato_id text NOT NULL,
 plato_id_normalized text GENERATED ALWAYS AS (lower(btrim(plato_id))) STORED,
 assigned_at timestamptz NOT NULL,ended_at timestamptz
);
CREATE TABLE public.plato_land_series4_seeding_draws(event_key text PRIMARY KEY,groups_snapshot jsonb NOT NULL);
CREATE TABLE public.plato_land_series4_group_match_results(
 match_id text PRIMARY KEY,event_key text NOT NULL,match_date date NOT NULL,round_no integer NOT NULL,
 group_name text NOT NULL,match_no integer NOT NULL,player_a_plato_id text NOT NULL,player_b_plato_id text NOT NULL,
 result_status text NOT NULL,score_a integer,score_b integer,updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.plato_land_series4_knockout_draw(singleton boolean PRIMARY KEY,bracket jsonb NOT NULL);
CREATE TABLE public.plato_land_series4_knockout_scores(match_id text PRIMARY KEY,score_a integer,score_b integer);
CREATE TABLE public.plato_land_series4_knockout_schedule(singleton boolean PRIMARY KEY,dates jsonb NOT NULL);
CREATE TABLE public.plato_land_league_series(series_number integer,league_code text,lifecycle_status text);
CREATE TABLE public.plato_land_series4_registration_settings(singleton boolean PRIMARY KEY,public_enabled boolean);
CREATE TABLE public.plato_land_prediction_campaigns(
 id uuid PRIMARY KEY,title text,description text,campaign_type text,status text,is_open boolean,
 opens_at timestamptz,closes_at timestamptz,questions jsonb,prize_rules jsonb,public_config jsonb,
 event_key text,created_at timestamptz NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION public.series4_public_features_status()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM public.plato_land_series4_registration_settings WHERE singleton AND public_enabled)
$$;
GRANT EXECUTE ON FUNCTION public.series4_public_features_status() TO anon,authenticated;

INSERT INTO public.plato_land_temp_player_id_history(id,player_id,plato_id,assigned_at,ended_at) VALUES
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000010','lleiila','2026-01-01',now()),
 ('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000010','LEiL4','2026-12-11',null);
INSERT INTO public.plato_land_series4_seeding_draws VALUES
 ('series4','[{"name":"A","players":[{"plato_id":"lleiila"}]}]'::jsonb);
INSERT INTO public.plato_land_series4_group_match_results
 (match_id,event_key,match_date,round_no,group_name,match_no,player_a_plato_id,player_b_plato_id,result_status,score_a,score_b)
 VALUES('G-A-1','series4','2026-12-12',1,'A',1,'lleiila','GuestB','completed',5,2);
INSERT INTO public.plato_land_series4_knockout_draw VALUES
 (true,'{"mode":"pre_draw_slots","resolvedSlots":{"A1":"lleiila"},"firstRound":[]}');
INSERT INTO public.plato_land_series4_knockout_schedule VALUES(true,'{}'::jsonb);
INSERT INTO public.plato_land_league_series VALUES(4,'official_backgammon','started');
INSERT INTO public.plato_land_series4_registration_settings VALUES(true,true);
INSERT INTO public.plato_land_prediction_campaigns
 (id,title,description,campaign_type,status,is_open,questions,public_config,event_key)
 VALUES
 ('10000000-0000-4000-8000-000000000001','published','synthetic','champion','published',false,
  '[{"id":"champion","options":["lleiila"],"actualAnswer":"secret","answer_key":"hidden"}]',
  '{"result_draft":{"winner_plato_ids":["lleiila"]}}','series4'),
 ('10000000-0000-4000-8000-000000000002','draft','synthetic','champion','draft',false,
  '[{"id":"champion","options":["lleiila"]}]','{}','series4'),
 ('10000000-0000-4000-8000-000000000003','result','synthetic','champion','closed',false,
  '[{"id":"champion","options":["lleiila"]}]',
  '{"result":{"status":"published","winner_plato_ids":["lleiila"],"prize_winner_plato_id":"lleiila"},"result_draft":{"winner_plato_ids":["lleiila"]}}','series4');

\i supabase/migrations/20261211120000_series4_current_ids_and_prediction_publication.sql

DO $test$
DECLARE active jsonb; campaign jsonb; campaign_count integer;
BEGIN
 active:=public.plato_temp_public_series4_active();
 IF active #>> '{groups,0,players,0,plato_id}' IS DISTINCT FROM 'LEiL4' THEN RAISE EXCEPTION 'public group ID was not canonicalized'; END IF;
 IF active #>> '{fixtures,0,player_a_plato_id}' IS DISTINCT FROM 'LEiL4' THEN RAISE EXCEPTION 'public fixture ID was not canonicalized'; END IF;
 IF active #>> '{bracket,resolvedSlots,A1}' IS DISTINCT FROM 'LEiL4' THEN RAISE EXCEPTION 'saved bracket ID was not canonicalized'; END IF;
 SELECT count(*) INTO campaign_count FROM public.series4_public_prediction_campaigns();
 IF campaign_count<>2 THEN RAISE EXCEPTION 'public feed exposed a draft or hid a published result'; END IF;
 SELECT to_jsonb(p) INTO campaign FROM public.series4_public_prediction_campaigns() p WHERE p.title='published';
 IF campaign #>> '{questions,0,options,0}' IS DISTINCT FROM 'lleiila' OR campaign #>> '{questions,0,displayOptions,0}' IS DISTINCT FROM 'LEiL4' THEN RAISE EXCEPTION 'public candidate value/display projection is incorrect'; END IF;
 IF campaign #> '{questions,0}' ?| ARRAY['actualAnswer','actual_answer','answer','answerKey','answer_key','correctAnswer','correct_answer','result'] THEN
   RAISE EXCEPTION 'unpublished answer material leaked to public campaign'; END IF;
 IF campaign #>> '{public_config}'<>'{}' THEN RAISE EXCEPTION 'unpublished result draft leaked'; END IF;
 SELECT to_jsonb(p) INTO campaign FROM public.series4_public_prediction_campaigns() p WHERE p.title='result';
 IF campaign #>> '{public_config,result,winner_plato_ids,0}' IS DISTINCT FROM 'LEiL4'
    OR campaign #>> '{public_config,result,prize_winner_plato_id}' IS DISTINCT FROM 'LEiL4' THEN
   RAISE EXCEPTION 'published result IDs were not canonicalized';
 END IF;
 IF has_function_privilege('anon','private.series4_resolve_current_plato_id(text)','EXECUTE') THEN
   RAISE EXCEPTION 'private ID resolver is directly executable by anon';
 END IF;
 IF NOT has_function_privilege('anon','public.series4_public_prediction_campaigns()','EXECUTE') THEN
   RAISE EXCEPTION 'public prediction RPC execute grant missing';
 END IF;
END $test$;
SELECT 'Synthetic Series 4 identity and public prediction projection checks passed' AS result;
