\set ON_ERROR_STOP on
\i supabase/migrations/20261214010000_mench_knockout_public_recovery.sql
\i supabase/migrations/20261214020000_mench_knockout_safe_reset.sql
DO $$
DECLARE
  owner_id uuid := '91000000-0000-4000-8000-000000000002';
  v14 uuid := '91000000-0000-4000-8000-000000000005';
  v15 uuid := '91000000-0000-4000-8000-000000000013';
  v16 uuid := '91000000-0000-4000-8000-000000000006';
  v_reset uuid := '91000000-0000-4000-8000-000000000007';
  v_hidden uuid := '91000000-0000-4000-8000-000000000008';
  v_post_result uuid := '91000000-0000-4000-8000-000000000009';
  v_official_result uuid := '91000000-0000-4000-8000-000000000010';
  v_started uuid := '91000000-0000-4000-8000-000000000011';
  manager_id uuid := '91000000-0000-4000-8000-000000000012';
  tournament_id uuid;
  expected_count integer;
  result_match text;
  reset_response jsonb;
  roster_before jsonb;
  roster_after jsonb;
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
  INSERT INTO public.tournaments(id,title,status,registration_open,series_name,game_type,platform_settings,registration_starts_at,registration_ends_at,starts_at)
  VALUES
    (v14,'Synthetic Mench 14','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,NULL,NULL,NULL),
    (v15,'Synthetic Mench 15','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,NULL,NULL,NULL),
    (v16,'Synthetic Mench 16','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,NULL,NULL,NULL),
    (v_reset,'Synthetic draw reset','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,pg_catalog.now()-interval '2 days',pg_catalog.now()-interval '1 hour',pg_catalog.now()+interval '1 day'),
    (v_hidden,'Synthetic hidden draw','published',false,'QA','منچ','{"publicBracket":false}'::jsonb,null,null,pg_catalog.now()+interval '1 day'),
    (v_post_result,'Synthetic reset blocked by knockout result','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,null,null,pg_catalog.now()+interval '1 day'),
    (v_official_result,'Synthetic reset blocked by official result','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,null,null,pg_catalog.now()+interval '1 day'),
    (v_started,'Synthetic reset blocked after start','published',false,'QA','منچ','{"publicBracket":true}'::jsonb,null,null,pg_catalog.now()-interval '1 minute');
  INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  SELECT roster.tournament_id,'approved',false,'individual','Synthetic Player '||series.n,'MenchQA'||right(roster.tournament_id::text,1)||'P'||series.n,gen_random_uuid()
  FROM (VALUES (v14,14),(v15,15),(v16,16),(v_reset,15),(v_hidden,2),(v_post_result,2),(v_official_result,2),(v_started,2)) roster(tournament_id,entrant_count)
  CROSS JOIN LATERAL generate_series(1,roster.entrant_count) AS series(n);
  INSERT INTO auth.users(id) VALUES(manager_id);
  INSERT INTO public.user_roles(user_id,role) VALUES(manager_id,'results_manager');

  FOR tournament_id, expected_count IN SELECT v14,14 UNION ALL SELECT v15,15 UNION ALL SELECT v16,16 LOOP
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
    IF expected_count=15 AND ((draw->>'preliminary_count')::integer<>7 OR (draw->>'bye_count')::integer<>1 OR (draw->>'main_round_size')::integer<>8) THEN
      RAISE EXCEPTION '15-player bracket must have 7 preliminary games, 1 bye and an 8-player main round';
    END IF;
    IF expected_count=16 AND ((draw->>'preliminary_count')::integer<>0 OR (draw->>'bye_count')::integer<>0 OR (draw->>'main_round_size')::integer<>16) THEN
      RAISE EXCEPTION '16-player bracket must start directly at 16 with no byes';
    END IF;

    public_bracket := public.tournament_knockout_public_bracket(tournament_id);
    IF public_bracket IS NULL THEN RAISE EXCEPTION 'public bracket missing before results for roster %',expected_count; END IF;
    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(public_bracket->'matches') value
      WHERE value->>'winner_plato_id' IS NOT NULL
    ) THEN
      RAISE EXCEPTION 'unresolved public matches must not expose a winner for roster %',expected_count;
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

  PERFORM public.tournament_knockout_create_draw(v_hidden);
  IF public.tournament_knockout_public_bracket(v_hidden) IS NOT NULL THEN RAISE EXCEPTION 'publicBracket=false bracket was exposed'; END IF;
  visible_index := public.tournament_knockout_public_index();
  IF NOT (visible_index ? v14::text) OR NOT (visible_index ? v16::text) OR (visible_index ? v_hidden::text) THEN RAISE EXCEPTION 'public index did not honor both visible brackets and the hidden bracket setting'; END IF;

  UPDATE public.tournaments
  SET registration_open=true,registration_starts_at=pg_catalog.now()-interval '2 days',registration_ends_at=pg_catalog.now()+interval '1 hour'
  WHERE id=v_reset;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_reset);
    RAISE EXCEPTION 'an open registration unexpectedly allowed a draw';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  UPDATE public.tournaments SET registration_open=false,registration_ends_at=pg_catalog.now()-interval '1 hour' WHERE id=v_reset;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'display_name',r.display_name,'plato_id',r.plato_id,'player_id',r.player_id,'status',r.status,'is_reserve',r.is_reserve,'registration_type',r.registration_type) ORDER BY r.id),'[]'::jsonb) INTO roster_before FROM public.registrations r WHERE r.tournament_id=v_reset;
  PERFORM public.tournament_knockout_create_draw(v_reset);
  snapshot := public.tournament_knockout_admin_snapshot(v_reset);
  IF snapshot->>'locked' IS DISTINCT FROM 'true' OR snapshot->>'can_reset_draw' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'owner should see a locked pre-start draw eligible for reset'; END IF;
  IF snapshot->>'eligible_count' IS DISTINCT FROM '15' OR (snapshot->'draw'->>'entrant_count')::integer<>15 OR jsonb_array_length(snapshot->'draw'->'matches')<>15 THEN
    RAISE EXCEPTION '15-player draw lifecycle fixture did not contain exactly 15 eligible players and matches';
  END IF;
  public_bracket := public.tournament_knockout_public_bracket(v_reset);
  IF public_bracket IS NULL OR NOT (public.tournament_knockout_public_index() ? v_reset::text) THEN RAISE EXCEPTION 'draw should be visible publicly before reset'; END IF;
  IF public_bracket->'matches'->0->'player_one'->>'plato_id' IS NULL THEN RAISE EXCEPTION 'the synthetic public draw should display a player Plato ID'; END IF;

  PERFORM set_config('request.jwt.claim.sub',manager_id::text,true);
  BEGIN
    PERFORM public.tournament_knockout_reset_draw(v_reset,'RESET_DRAW_AND_REOPEN_REGISTRATION');
    RAISE EXCEPTION 'a non-owner result manager unexpectedly reset a draw';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  BEGIN
    PERFORM public.tournament_knockout_reset_draw(v_reset,'');
    RAISE EXCEPTION 'a reset without the explicit confirmation token unexpectedly succeeded';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id=v_reset)<>1
     OR (SELECT count(*) FROM private.tournament_knockout_draw_reset_audit a WHERE a.tournament_id=v_reset)<>0 THEN
    RAISE EXCEPTION 'a denied reset changed draw or audit state';
  END IF;

  reset_response := public.tournament_knockout_reset_draw(v_reset,'RESET_DRAW_AND_REOPEN_REGISTRATION');
  IF reset_response->>'draw_removed' IS DISTINCT FROM 'true' OR reset_response->>'registration_open' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'owner reset did not atomically remove draw and reopen registration';
  END IF;
  snapshot := public.tournament_knockout_admin_snapshot(v_reset);
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'display_name',r.display_name,'plato_id',r.plato_id,'player_id',r.player_id,'status',r.status,'is_reserve',r.is_reserve,'registration_type',r.registration_type) ORDER BY r.id),'[]'::jsonb) INTO roster_after FROM public.registrations r WHERE r.tournament_id=v_reset;
  IF snapshot->>'locked' IS DISTINCT FROM 'false' OR snapshot->'draw' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'reset draw remained in manager snapshot'; END IF;
  IF snapshot->>'can_reset_draw' IS DISTINCT FROM 'false' OR jsonb_array_length(snapshot->'reset_history')<>1 THEN RAISE EXCEPTION 'owner audit history did not persist after reset'; END IF;
  IF roster_after IS DISTINCT FROM roster_before OR jsonb_array_length(roster_after)<>15 THEN RAISE EXCEPTION 'reset changed existing registration or player identity rows'; END IF;
  IF NOT (SELECT registration_open AND registration_starts_at IS NULL AND registration_ends_at IS NULL FROM public.tournaments WHERE id=v_reset) THEN
    RAISE EXCEPTION 'reset did not reopen registration and clear its schedule gates';
  END IF;
  IF public.tournament_knockout_public_bracket(v_reset) IS NOT NULL OR public.tournament_knockout_public_index() ? v_reset::text THEN
    RAISE EXCEPTION 'cleared draw remained public after reset';
  END IF;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_reset);
    RAISE EXCEPTION 'open registration unexpectedly allowed a replacement draw';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  UPDATE public.tournaments SET registration_open=false WHERE id=v_reset;
  PERFORM public.tournament_knockout_create_draw(v_reset);
  snapshot := public.tournament_knockout_admin_snapshot(v_reset);
  IF snapshot->>'locked' IS DISTINCT FROM 'true' OR jsonb_array_length(snapshot->'reset_history')<>1 THEN
    RAISE EXCEPTION 'redraw did not use the official draw table or preserve reset audit history';
  END IF;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id=v_reset)<>1 THEN
    RAISE EXCEPTION 'reset/redraw produced more than one official draw';
  END IF;
  public_bracket := public.tournament_knockout_public_bracket(v_reset);
  IF public_bracket IS NULL OR NOT (public.tournament_knockout_public_index() ? v_reset::text) THEN RAISE EXCEPTION 'redraw was not published through the official bracket RPC'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_reset);
    RAISE EXCEPTION 'duplicate locked draw unexpectedly succeeded';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  PERFORM public.tournament_knockout_create_draw(v_post_result);
  snapshot := public.tournament_knockout_admin_snapshot(v_post_result);
  SELECT value->>'key' INTO result_match FROM jsonb_array_elements(snapshot->'draw'->'matches') value WHERE value->>'stage'='final';
  PERFORM public.tournament_knockout_save_result(v_post_result,result_match,4,3,'');
  IF public.tournament_knockout_admin_snapshot(v_post_result)->>'can_reset_draw' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'a draw with a saved result must not be reset-eligible'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_reset_draw(v_post_result,'RESET_DRAW_AND_REOPEN_REGISTRATION');
    RAISE EXCEPTION 'draw with official match result unexpectedly reset';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id=v_post_result)<>1
     OR (SELECT count(*) FROM public.tournament_knockout_result_history h WHERE h.tournament_id=v_post_result)<>1 THEN
    RAISE EXCEPTION 'blocked post-result reset changed draw or history';
  END IF;

  PERFORM public.tournament_knockout_create_draw(v_official_result);
  INSERT INTO public.tournament_results(tournament_id,player_id) VALUES(v_official_result,gen_random_uuid());
  IF public.tournament_knockout_admin_snapshot(v_official_result)->>'can_reset_draw' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'a tournament_results row must disable reset'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_reset_draw(v_official_result,'RESET_DRAW_AND_REOPEN_REGISTRATION');
    RAISE EXCEPTION 'draw with an official tournament result unexpectedly reset';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id=v_official_result)<>1 THEN RAISE EXCEPTION 'official result guard removed a draw'; END IF;

  PERFORM public.tournament_knockout_create_draw(v_started);
  IF public.tournament_knockout_admin_snapshot(v_started)->>'can_reset_draw' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'a started tournament must not be reset-eligible'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_reset_draw(v_started,'RESET_DRAW_AND_REOPEN_REGISTRATION');
    RAISE EXCEPTION 'started tournament draw unexpectedly reset';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id=v_started)<>1 THEN RAISE EXCEPTION 'started-tournament guard removed a draw'; END IF;

  IF has_function_privilege('anon','public.tournament_knockout_reset_draw(uuid,text)','EXECUTE')
     OR has_table_privilege('authenticated','private.tournament_knockout_draw_reset_audit','SELECT') THEN
    RAISE EXCEPTION 'reset RPC or private audit table grants are broader than intended';
  END IF;
  RAISE NOTICE 'PASS: synthetic 14/16-player Mench draws, existing progression/score/public tests, complete owner-only reset and reopen, re-draw, audit preservation, unauthorized/confirmation/result/history/start/duplicate guards';
END;
$$;

\i supabase/rollback/20261214020000_mench_knockout_safe_reset.sql
DO $$
BEGIN
  IF has_function_privilege('authenticated','public.tournament_knockout_reset_draw(uuid,text)','EXECUTE') THEN
    RAISE EXCEPTION 'reset RPC is still callable after isolated rollback';
  END IF;
  IF (SELECT count(*) FROM private.tournament_knockout_draw_reset_audit a WHERE a.tournament_id='91000000-0000-4000-8000-000000000007')<>1 THEN
    RAISE EXCEPTION 'safe rollback removed or changed the reset audit record';
  END IF;
  IF (SELECT count(*) FROM public.tournament_knockout_draws d WHERE d.tournament_id='91000000-0000-4000-8000-000000000007')<>1 THEN
    RAISE EXCEPTION 'safe rollback changed the official redraw';
  END IF;
  RAISE NOTICE 'PASS: reset-feature rollback revokes only the new operation and preserves audit history and the current official draw';
END;
$$;
