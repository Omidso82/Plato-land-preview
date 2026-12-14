\set ON_ERROR_STOP on
\i supabase/migrations/20261211210000_general_tournament_knockout.sql
\i supabase/migrations/20261214120000_public_mench_knockout_rules.sql
DO $$
DECLARE
  v_tournament_id uuid := '91000000-0000-4000-8000-000000000001';
  v_draft_tournament_id uuid := '91000000-0000-4000-8000-000000000004';
  owner_id uuid := '91000000-0000-4000-8000-000000000002';
  guest_id uuid := '91000000-0000-4000-8000-000000000003';
  snapshot jsonb;
  draw jsonb;
  public_bracket jsonb;
  match_row jsonb;
  match_key text;
  preliminary_keys text[];
  first_pre text;
  score_history integer;
  expected integer;
  got integer;
BEGIN
  IF has_function_privilege('anon','public.tournament_knockout_create_draw(uuid)','EXECUTE') THEN RAISE EXCEPTION 'anon unexpectedly has draw permission'; END IF;
  IF has_function_privilege('authenticated','public.tournament_knockout_save_result(uuid,text,integer,integer,text)','EXECUTE') IS FALSE THEN RAISE EXCEPTION 'authenticated RPC grant is missing'; END IF;
  IF has_table_privilege('anon','public.tournament_knockout_draws','SELECT') THEN RAISE EXCEPTION 'anon unexpectedly has direct draw-table access'; END IF;
  INSERT INTO auth.users(id) VALUES(owner_id),(guest_id);
  INSERT INTO public.user_roles(user_id,role) VALUES(owner_id,'owner');
  INSERT INTO public.tournaments(id,title,status,registration_open,series_name,game_type)
  VALUES(v_tournament_id,'Synthetic 23-player knockout','published',false,'QA','Chess');
  INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  SELECT v_tournament_id,'approved',false,'individual','Synthetic Player '||n,'QAPlayer'||n,gen_random_uuid()
  FROM generate_series(1,23) n;
  INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  VALUES
    (v_tournament_id,'pending',false,'individual','Pending Player','PendingQA',gen_random_uuid()),
    (v_tournament_id,'approved',true,'individual','Reserve Player','ReserveQA',gen_random_uuid()),
    (v_tournament_id,'approved',false,'team','Team Entry','TeamQA',gen_random_uuid());
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  UPDATE public.tournaments
  SET registration_open=true, registration_ends_at=pg_catalog.now()+interval '1 hour', starts_at=pg_catalog.now()-interval '1 minute'
  WHERE id=v_tournament_id;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_tournament_id);
    RAISE EXCEPTION 'a tournament with registration still open unexpectedly allowed a draw';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  UPDATE public.tournaments SET registration_open=false, registration_ends_at=NULL, starts_at=NULL WHERE id=v_tournament_id;
  INSERT INTO public.tournaments(id,title,status,registration_open,series_name,game_type)
  VALUES(v_draft_tournament_id,'Private draft knockout','published',false,'QA','Chess');
  INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
  VALUES
    (v_draft_tournament_id,'approved',false,'individual','Private One','PrivateQA1',gen_random_uuid()),
    (v_draft_tournament_id,'approved',false,'individual','Private Two','PrivateQA2',gen_random_uuid());

  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  public_bracket := public.tournament_knockout_create_draw(v_draft_tournament_id);
  IF (public_bracket->'draw'->>'bye_count')::integer<>0 OR (public_bracket->'draw'->>'preliminary_count')::integer<>0 THEN RAISE EXCEPTION 'a power-of-two roster must not receive artificial byes'; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(public_bracket->'draw'->'matches') m WHERE m->>'stage'='final')<>1 THEN RAISE EXCEPTION 'two players should proceed directly to the final'; END IF;
  UPDATE public.tournaments SET status='draft' WHERE id=v_draft_tournament_id;
  snapshot := public.tournament_knockout_create_draw(v_tournament_id);
  draw := snapshot->'draw';
  IF (draw->>'entrant_count')::integer<>23 THEN RAISE EXCEPTION 'expected 23 approved individuals, got %',draw->>'entrant_count'; END IF;
  IF (draw->>'main_round_size')::integer<>16 THEN RAISE EXCEPTION 'expected 16-player main round'; END IF;
  IF (draw->>'preliminary_count')::integer<>7 THEN RAISE EXCEPTION 'expected 7 preliminary games'; END IF;
  IF (draw->>'bye_count')::integer<>9 THEN RAISE EXCEPTION 'expected 9 byes'; END IF;
  SELECT count(*) INTO got FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary';
  IF got<>7 THEN RAISE EXCEPTION 'expected 7 preliminary match rows, got %',got; END IF;
  SELECT count(*) INTO got FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='R16';
  IF got<>8 THEN RAISE EXCEPTION 'expected 8 round-of-16 games, got %',got; END IF;
  SELECT count(*) INTO got FROM (
    SELECT m->'slot_one'->>'registration_id' AS id FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
    UNION ALL SELECT m->'slot_two'->>'registration_id' FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
  ) p;
  IF got<>14 OR (SELECT count(DISTINCT id) FROM (
    SELECT m->'slot_one'->>'registration_id' AS id FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
    UNION ALL SELECT m->'slot_two'->>'registration_id' FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
  ) p)<>14 THEN RAISE EXCEPTION 'preliminary roster must contain 14 distinct entrants'; END IF;
  IF jsonb_array_length(draw->'bye_entrants')<>9 THEN RAISE EXCEPTION 'bye roster must contain 9 players'; END IF;
  IF (SELECT count(DISTINCT id) FROM (
    SELECT value->>'registration_id' id FROM jsonb_array_elements(draw->'bye_entrants')
    UNION ALL SELECT m->'slot_one'->>'registration_id' FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
    UNION ALL SELECT m->'slot_two'->>'registration_id' FROM jsonb_array_elements(draw->'matches') m WHERE m->>'stage'='preliminary'
  ) roster)<>23 THEN RAISE EXCEPTION 'draw roster must contain each of the 23 eligible entrants exactly once'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_create_draw(v_tournament_id);
    RAISE EXCEPTION 'a locked draw was unexpectedly replaced';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  SELECT array_agg(m->>'key' ORDER BY ordinality) INTO preliminary_keys
  FROM jsonb_array_elements(draw->'matches') WITH ORDINALITY AS x(m,ordinality)
  WHERE m->>'stage'='preliminary';
  first_pre := preliminary_keys[1];
  PERFORM public.tournament_knockout_save_result(v_tournament_id,first_pre,5,3,'');
  PERFORM public.tournament_knockout_save_result(v_tournament_id,first_pre,6,3,'اصلاح امتیاز مقدماتی');
  PERFORM public.tournament_knockout_save_result(v_tournament_id,first_pre,2,6,'اصلاح برندهٔ مقدماتی');
  FOR match_key IN SELECT key_name FROM unnest(preliminary_keys) AS keys(key_name) WHERE key_name<>first_pre LOOP
    PERFORM public.tournament_knockout_save_result(v_tournament_id,match_key,5,2,'');
  END LOOP;
  FOR match_row IN SELECT m FROM jsonb_array_elements((public.tournament_knockout_admin_snapshot(v_tournament_id)->'draw'->'matches')) m WHERE m->>'stage' IN ('R16','R8','R4','final') ORDER BY (m->>'round')::integer,(m->>'key')
  LOOP
    match_key := match_row->>'key';
    PERFORM public.tournament_knockout_save_result(v_tournament_id,match_key,5,1,'');
  END LOOP;
  snapshot := public.tournament_knockout_admin_snapshot(v_tournament_id);
  draw := snapshot->'draw';
  SELECT count(*) INTO score_history FROM public.tournament_knockout_result_history h WHERE h.tournament_id=v_tournament_id;
  IF score_history<>24 THEN RAISE EXCEPTION 'expected 24 result audit rows (22 first results + two corrections), got %',score_history; END IF;
  SELECT count(*) INTO expected FROM jsonb_array_elements(draw->'matches') m WHERE m->>'winner_registration_id' IS NOT NULL;
  IF expected<>22 THEN RAISE EXCEPTION 'all 22 matches should be complete, got %',expected; END IF;
  public_bracket := public.tournament_knockout_public_bracket(v_tournament_id);
  IF public_bracket IS NULL THEN RAISE EXCEPTION 'published locked bracket should be publicly readable'; END IF;
  IF public_bracket::text LIKE '%registration_id%' OR public_bracket::text LIKE '%player_id%' THEN RAISE EXCEPTION 'public bracket leaked internal identifiers'; END IF;
  IF public_bracket->'matches' IS NULL OR jsonb_array_length(public_bracket->'matches')<>22 THEN RAISE EXCEPTION 'public bracket must show all 22 matches'; END IF;
  IF public.tournament_knockout_public_bracket(v_draft_tournament_id) IS NOT NULL THEN RAISE EXCEPTION 'unpublished draft bracket was exposed'; END IF;
  IF (public.tournament_knockout_public_index()::text LIKE '%'||v_draft_tournament_id::text||'%') THEN RAISE EXCEPTION 'unpublished draft draw appeared in public index'; END IF;
  BEGIN
    PERFORM public.tournament_knockout_save_result(v_tournament_id,first_pre,7,1,'اصلاح پس از پایان');
    RAISE EXCEPTION 'winner change with scored downstream rounds unexpectedly succeeded';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub',guest_id::text,true);
  BEGIN
    PERFORM public.tournament_knockout_save_result(v_tournament_id,first_pre,5,2,'');
    RAISE EXCEPTION 'guest unexpectedly changed a result';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'PASS: 23 synthetic approved entrants => 7 preliminary matches + 9 byes => a 16-player round; locked draw, automatic promotion, result correction audit, complete public bracket, and guest write denial';
END;
$$;

DO $$
DECLARE
  target_id uuid := 'd0c00d7d-c544-42d7-9bc6-a49163f3d430';
  owner_id uuid := '91000000-0000-4000-8000-000000000005';
  draw jsonb;
  public_bracket jsonb;
  match_row jsonb;
  stage_name text;
  entrant_count integer;
  expected_matches integer;
BEGIN
  INSERT INTO auth.users(id) VALUES(owner_id);
  INSERT INTO public.user_roles(user_id,role) VALUES(owner_id,'owner');
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);

  INSERT INTO public.tournaments(id,title,status,registration_open,series_name,game_type,platform_settings)
  VALUES(target_id,'Synthetic Mench Singles Knockout','published',true,'سری اول','منچ','{"publicDraw":true,"publicBracket":true}'::jsonb);

  FOREACH entrant_count IN ARRAY ARRAY[14,16] LOOP
    DELETE FROM public.tournament_knockout_result_history WHERE tournament_id=target_id;
    DELETE FROM public.tournament_knockout_draws WHERE tournament_id=target_id;
    DELETE FROM public.registrations WHERE tournament_id=target_id;
    UPDATE public.tournaments SET registration_open=true,registration_ends_at=pg_catalog.now()+interval '1 hour',platform_settings='{"publicDraw":true,"publicBracket":true}'::jsonb WHERE id=target_id;
    INSERT INTO public.registrations(tournament_id,status,is_reserve,registration_type,display_name,plato_id,player_id)
    SELECT target_id,'approved',false,'individual','Synthetic Mench '||n,'MenchQA'||n,gen_random_uuid()
    FROM generate_series(1,entrant_count) n;

    BEGIN
      PERFORM public.tournament_knockout_create_draw(target_id);
      RAISE EXCEPTION 'a Mench draw was created while registration was open';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    IF EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=target_id) THEN
      RAISE EXCEPTION 'open-registration guard left a draw in storage';
    END IF;

    UPDATE public.tournaments SET registration_open=false,registration_ends_at=NULL WHERE id=target_id;
    draw := public.tournament_knockout_create_draw(target_id)->'draw';
    expected_matches := entrant_count;
    IF jsonb_array_length(draw->'matches')<>expected_matches THEN
      RAISE EXCEPTION 'expected % total matches for %, got %',expected_matches,entrant_count,jsonb_array_length(draw->'matches');
    END IF;
    IF (draw->>'preliminary_count')::integer<>(CASE WHEN entrant_count=14 THEN 6 ELSE 0 END) OR
       (draw->>'bye_count')::integer<>(CASE WHEN entrant_count=14 THEN 2 ELSE 0 END) THEN
      RAISE EXCEPTION 'unexpected preliminary or BYE counts for % entrants',entrant_count;
    END IF;
    IF NOT EXISTS(
      SELECT 1 FROM jsonb_array_elements(draw->'matches') m
      WHERE m->>'stage'='third_place'
        AND m->'slot_one'->>'source_result'='loser'
        AND m->'slot_two'->>'source_result'='loser'
    ) THEN RAISE EXCEPTION 'third-place match is missing semifinal-loser links'; END IF;

    BEGIN
      PERFORM public.tournament_knockout_save_result(target_id,
        (SELECT value->>'key' FROM jsonb_array_elements(draw->'matches') value WHERE value->>'stage'<>'final' AND value->>'stage'<>'third_place' LIMIT 1),3,0,'آزمون امتیاز نامعتبر');
      RAISE EXCEPTION 'a 3-point ordinary match was accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    FOR match_row IN
      SELECT value FROM jsonb_array_elements(draw->'matches') WITH ORDINALITY AS item(value,ordinality)
      ORDER BY (value->>'round')::integer,ordinality
    LOOP
      stage_name := match_row->>'stage';
      IF stage_name='third_place' THEN CONTINUE; END IF;
      IF stage_name='final' THEN
        PERFORM public.tournament_knockout_save_result(target_id,match_row->>'key',4,0,'');
      ELSE
        PERFORM public.tournament_knockout_save_result(target_id,match_row->>'key',2,0,'');
      END IF;
    END LOOP;
    PERFORM public.tournament_knockout_save_result(target_id,'THIRD-PLACE',4,0,'');

    BEGIN
      PERFORM public.tournament_knockout_save_result(target_id,'FINAL-1',3,0,'آزمون امتیاز نامعتبر');
      RAISE EXCEPTION 'a 3-point final was accepted';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    public_bracket := public.tournament_knockout_public_bracket(target_id);
    IF jsonb_array_length(public_bracket->'matches')<>expected_matches THEN
      RAISE EXCEPTION 'public bracket did not include all % matches',expected_matches;
    END IF;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public_bracket->'matches') m WHERE m->>'stage'='third_place' AND m->>'score_one'='4') THEN
      RAISE EXCEPTION 'public bracket omitted the completed third-place result';
    END IF;
    IF NOT (public.tournament_knockout_public_index() @> to_jsonb(target_id)) THEN
      RAISE EXCEPTION 'public bracket setting true did not publish the draw';
    END IF;

    UPDATE public.tournaments SET platform_settings='{"publicDraw":false,"publicBracket":true}'::jsonb WHERE id=target_id;
    IF public.tournament_knockout_public_bracket(target_id) IS NOT NULL OR public.tournament_knockout_public_index() @> to_jsonb(target_id) THEN
      RAISE EXCEPTION 'public bracket was exposed while the public-draw setting was false';
    END IF;
    UPDATE public.tournaments SET platform_settings='{"publicDraw":true,"publicBracket":false}'::jsonb WHERE id=target_id;
    IF public.tournament_knockout_public_bracket(target_id) IS NOT NULL OR public.tournament_knockout_public_index() @> to_jsonb(target_id) THEN
      RAISE EXCEPTION 'public bracket was exposed while the public-bracket setting was false';
    END IF;

    DELETE FROM public.tournament_knockout_result_history WHERE tournament_id=target_id;
    DELETE FROM public.tournament_knockout_draws WHERE tournament_id=target_id;
    UPDATE public.tournaments SET registration_open=true,platform_settings='{"publicDraw":true,"publicBracket":true}'::jsonb WHERE id=target_id;
    IF EXISTS(SELECT 1 FROM public.tournament_knockout_draws WHERE tournament_id=target_id)
       OR public.tournament_knockout_public_bracket(target_id) IS NOT NULL
       OR public.tournament_knockout_public_index() @> to_jsonb(target_id) THEN
      RAISE EXCEPTION 'removed trial draw remained publicly visible';
    END IF;
  END LOOP;
  RAISE NOTICE 'PASS: isolated 14/16-player Mench brackets, automatic winner and semifinal-loser advancement, 2/4-point results, public visibility toggle, and removed-draw visibility';
END;
$$;
