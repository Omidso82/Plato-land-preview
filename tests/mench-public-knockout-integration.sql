\set ON_ERROR_STOP on
\i supabase/migrations/20261214010000_mench_knockout_public_recovery.sql
DO $$
DECLARE
  owner_id uuid := '91000000-0000-4000-8000-000000000002';
  v14 uuid := '91000000-0000-4000-8000-000000000005';
  v16 uuid := '91000000-0000-4000-8000-000000000006';
  v_reset uuid := '91000000-0000-4000-8000-000000000007';
  tournament_id uuid;
  expected_count integer;
  draw jsonb;
  snapshot jsonb;
  public_bracket jsonb;
  match_row jsonb;
  match_key text;
  first_ordinary text;
  final_key text;
  bronze_key text;
  visible_index jsonb;
BEGIN
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  INSERT INTO public.tournaments(id,title,status,registration_open,series_name,game_type,platform_settings)
  VALUES
    (v14,'Synthetic Mench 14','published',false,'QA','منچ','{"publicBracket":true}'::jsonb),
    (v16,'Synthetic Mench 16 hidden','published',false,'QA','منچ','{"publicBracket":false}'::jsonb),
    (v_reset,'Synthetic draw reset','published',false,'QA','منچ','{"publicBracket":true}'::jsonb);
  INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  SELECT roster.tournament_id,'approved',false,'individual','Synthetic Player '||series.n,'MenchQA'||right(roster.tournament_id::text,1)||'P'||series.n,gen_random_uuid()
  FROM (VALUES (v14,14),(v16,16),(v_reset,2)) roster(tournament_id,entrant_count)
  CROSS JOIN LATERAL generate_series(1,roster.entrant_count) AS series(n);

  FOR tournament_id, expected_count IN SELECT v14,14 UNION ALL SELECT v16,16 LOOP
    PERFORM public.tournament_knockout_create_draw(tournament_id);
    snapshot := public.tournament_knockout_admin_snapshot(tournament_id);
    draw := snapshot->'draw';
    IF (draw->>'entrant_count')::integer<>expected_count THEN RAISE EXCEPTION 'expected % entrants, got %',expected_count,draw->>'entrant_count'; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='final')<>1 THEN RAISE EXCEPTION 'expected exactly one final for % entrants',expected_count; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='R4')<>2 THEN RAISE EXCEPTION 'expected two semifinals for % entrants',expected_count; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='third_place')<>1 THEN RAISE EXCEPTION 'expected one third-place match for % entrants',expected_count; END IF;
    IF jsonb_array_length(draw->'matches')<>expected_count THEN RAISE EXCEPTION 'expected % total matches including third-place match; got %',expected_count,jsonb_array_length(draw->'matches'); END IF;
    IF expected_count=14 AND ((draw->>'preliminary_count')::integer<>6 OR (draw->>'bye_count')::integer<>2 OR (draw->>'main_round_size')::integer<>8) THEN
      RAISE EXCEPTION '14-player bracket must have 6 preliminary games, 2 byes and an 8-player main round';
    END IF;
    IF expected_count=16 AND ((draw->>'preliminary_count')::integer<>0 OR (draw->>'bye_count')::integer<>0 OR (draw->>'main_round_size')::integer<>16) THEN
      RAISE EXCEPTION '16-player bracket must start directly at 16 with no byes';
    END IF;

    SELECT value->>'key' INTO first_ordinary
    FROM jsonb_array_elements(draw->'matches') value
    WHERE value->>'stage' NOT IN ('final','third_place')
    ORDER BY (value->>'round')::integer,value->>'key' LIMIT 1;
    BEGIN
      PERFORM public.tournament_knockout_save_result(tournament_id,first_ordinary,3,1,'');
      RAISE EXCEPTION 'ordinary Mench result above two points unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    FOR match_key IN
      SELECT value->>'key' FROM jsonb_array_elements(draw->'matches') value
      WHERE value->>'stage' NOT IN ('final','third_place')
      ORDER BY (value->>'round')::integer,value->>'key'
    LOOP
      PERFORM public.tournament_knockout_save_result(tournament_id,match_key,2,1,'');
    END LOOP;

    SELECT value->>'key' INTO final_key FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='final';
    SELECT value->>'key' INTO bronze_key FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='third_place';
    BEGIN
      PERFORM public.tournament_knockout_save_result(tournament_id,final_key,3,2,'');
      RAISE EXCEPTION 'Mench final below four points unexpectedly succeeded';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    PERFORM public.tournament_knockout_save_result(tournament_id,final_key,4,3,'');
    PERFORM public.tournament_knockout_save_result(tournament_id,bronze_key,4,2,'');

    snapshot := public.tournament_knockout_admin_snapshot(tournament_id);
    draw := snapshot->'draw';
    SELECT value INTO match_row FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='final';
    IF match_row->>'winner_registration_id' IS NULL THEN RAISE EXCEPTION 'final winner was not recorded for % entrants',expected_count; END IF;
    SELECT value INTO match_row FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='third_place';
    IF match_row->>'winner_registration_id' IS NULL THEN
      RAISE EXCEPTION 'final and third-place winner were not recorded for % entrants',expected_count;
    END IF;
    SELECT value INTO first_semifinal FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='R4' ORDER BY value->>'key' LIMIT 1;
    SELECT value INTO second_semifinal FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='R4' ORDER BY value->>'key' OFFSET 1 LIMIT 1;
    SELECT value INTO third_match FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'='third_place';
    public_bracket := public.tournament_knockout_public_bracket(tournament_id);
    IF public_bracket IS NULL THEN RAISE EXCEPTION 'public bracket missing for publicBracket=true, roster %',expected_count; END IF;
    IF public_bracket::text LIKE '%registration_id%' OR public_bracket::text LIKE '%player_id%' THEN RAISE EXCEPTION 'public bracket leaked internal identifiers'; END IF;
    IF jsonb_array_length(public_bracket->'matches')<>expected_count THEN RAISE EXCEPTION 'public bracket does not include all ordinary, final and third-place matches'; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(public_bracket->'matches') m WHERE m->>'stage'='third_place'
        AND m->'player_one'->>'plato_id' IS NOT NULL AND m->'player_two'->>'plato_id' IS NOT NULL)<>1 THEN
      RAISE EXCEPTION 'both semifinal losers must automatically appear in the public third-place match';
    END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(public_bracket->'matches') m WHERE m->>'stage'='final'
        AND m->'player_one'->>'plato_id' IS NOT NULL AND m->'player_two'->>'plato_id' IS NOT NULL)<>1 THEN
      RAISE EXCEPTION 'both semifinal winners must automatically appear in the public final';
    END IF;
  END LOOP;

  IF public.tournament_knockout_public_bracket(v16) IS NOT NULL THEN RAISE EXCEPTION 'publicBracket=false bracket was exposed'; END IF;
  visible_index := public.tournament_knockout_public_index();
  IF NOT (visible_index ? v14::text) OR (visible_index ? v16::text) THEN RAISE EXCEPTION 'public index did not honor both publicBracket settings'; END IF;

  PERFORM public.tournament_knockout_create_draw(v_reset);
  IF (public.tournament_knockout_admin_snapshot(v_reset)->>'locked')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'synthetic draw was not created'; END IF;
  UPDATE public.tournaments SET registration_open=true,registration_ends_at=pg_catalog.now()+interval '1 hour' WHERE id=v_reset;
  DELETE FROM public.tournament_knockout_draws WHERE tournament_id=v_reset;
  snapshot := public.tournament_knockout_admin_snapshot(v_reset);
  IF (snapshot->>'locked')::boolean IS NOT FALSE OR snapshot->'draw' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'cleared synthetic draw remained in the manager snapshot'; END IF;
  IF public.tournament_knockout_public_bracket(v_reset) IS NOT NULL OR public.tournament_knockout_public_index() ? v_reset::text THEN
    RAISE EXCEPTION 'cleared synthetic draw remained public after registration reopened';
  END IF;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_reset);
    RAISE EXCEPTION 'an open registration unexpectedly allowed another draw';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  RAISE NOTICE 'PASS: synthetic 14/16-player Mench draws, 2/4-point validation, semifinal winner/loser promotion, final and third-place results, public visibility settings, public index privacy, and cleared test-draw reset';
END;
$$;
