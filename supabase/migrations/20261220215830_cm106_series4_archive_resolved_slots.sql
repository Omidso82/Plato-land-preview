-- CM106: resolve archived pre-draw slots using only IDs already public in group results.
-- Preserve archived visibility, direct-ID legacy draws, scores, progression, existing ACL.
CREATE OR REPLACE FUNCTION public.plato_temp_public_series4_archive()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bracket jsonb;
  v_public_ids text[];
begin
  if not plato_temp_internal.public_archive_available(4) then
    return null;
  end if;
  select bracket into strict v_bracket from public.plato_land_series4_knockout_draw where singleton;
  -- Only IDs already present in the public group results may resolve new-style slots.
  select array_agg(id) into v_public_ids from (
    select player_a_plato_id as id from public.plato_land_series4_group_match_results
    union select player_b_plato_id as id from public.plato_land_series4_group_match_results
  ) public_ids;
  return jsonb_build_object(
    'bracket', jsonb_build_object(
      'firstRound', (select jsonb_agg(jsonb_build_object(
        'id', item->>'id',
        'a', jsonb_build_object('plato_id', case when v_bracket->>'mode' = 'pre_draw_slots' then
          case when (v_bracket->'resolvedSlots'->>(item->'a'->>'plato_id')) = any(v_public_ids)
            then v_bracket->'resolvedSlots'->>(item->'a'->>'plato_id') else null end
          else item->'a'->>'plato_id' end),
        'b', jsonb_build_object('plato_id', case when v_bracket->>'mode' = 'pre_draw_slots' then
          case when (v_bracket->'resolvedSlots'->>(item->'b'->>'plato_id')) = any(v_public_ids)
            then v_bracket->'resolvedSlots'->>(item->'b'->>'plato_id') else null end
          else item->'b'->>'plato_id' end)
      ) order by pos) from jsonb_array_elements(v_bracket->'firstRound') with ordinality as x(item,pos)),
      'laterRounds', (select jsonb_agg((
        select jsonb_agg(jsonb_build_object(
          'id', item->>'id', 'fromA', item->>'fromA', 'fromB', item->>'fromB'
        ) order by pos) from jsonb_array_elements(stage) with ordinality as x(item,pos)
      ) order by round_no) from jsonb_array_elements(v_bracket->'laterRounds') with ordinality as r(stage,round_no)),
      'thirdPlace', jsonb_build_object('id',v_bracket->'thirdPlace'->>'id',
        'fromA',v_bracket->'thirdPlace'->>'fromA','fromB',v_bracket->'thirdPlace'->>'fromB')
    ),
    'scores', (select jsonb_agg(jsonb_build_object(
      'match_id', match_id, 'score_a', score_a, 'score_b', score_b
    ) order by match_id) from public.plato_land_series4_knockout_scores),
    'groups', (select jsonb_agg(jsonb_build_object(
      'match_id', match_id, 'group_name', group_name,
      'player_a', player_a_plato_id, 'player_b', player_b_plato_id,
      'result_status', result_status, 'score_a', score_a, 'score_b', score_b
    ) order by group_name, round_no, match_no) from public.plato_land_series4_group_match_results)
  );
end;
$function$;
