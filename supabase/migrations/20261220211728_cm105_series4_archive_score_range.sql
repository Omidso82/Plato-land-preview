-- CM105: align the Series 4 archive-only preflight with the approved 5–7 / 0–4 score rule.
-- No data writes, lifecycle transitions, grants, or public endpoint changes.
CREATE OR REPLACE FUNCTION plato_temp_internal.series4_completion_preflight()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_draw public.plato_land_series4_knockout_draw%rowtype;
  v_groups integer;
  v_pending integer;
  v_versions jsonb;
  v_group_source jsonb;
  v_expected integer;
  v_scores jsonb;
  v_matched integer;
  v_matches text[];
begin
  select * into v_draw from public.plato_land_series4_knockout_draw where singleton;
  select count(*),
         count(*) filter (where result_status is null or result_status not in ('completed', 'double_no_show')
           or (result_status = 'completed' and (score_a is null or score_b is null or score_a < 0 or score_b < 0 or score_a = score_b))
           or (result_status = 'double_no_show' and (score_a is not null or score_b is not null))),
         jsonb_object_agg(match_id, version),
         jsonb_agg(jsonb_build_array(match_id, version, result_status, score_a, score_b) order by match_id)
    into v_groups, v_pending, v_versions, v_group_source
    from public.plato_land_series4_group_match_results;

  if v_draw.bracket is null then
    return jsonb_build_object('ready_for_approval', false, 'reason', 'missing_official_bracket');
  end if;
  if v_groups not in (48, 72) or v_pending <> 0 or v_versions is distinct from v_draw.group_versions then
    return jsonb_build_object('ready_for_approval', false, 'reason', 'group_stage_unresolved');
  end if;

  v_expected := case v_groups when 48 then 16 else 32 end;
  -- The existing save RPC validates round sizes, entrant uniqueness, and all predecessor links.
  select array_agg(item->>'id') into v_matches
  from (
    select jsonb_array_elements(v_draw.bracket->'firstRound') as item
    union all
    select jsonb_array_elements(round.matches)
    from jsonb_array_elements(v_draw.bracket->'laterRounds') as round(matches)
    union all
    select v_draw.bracket->'thirdPlace'
  ) bracket_matches;

  if cardinality(v_matches) is distinct from v_expected
     or (select count(distinct match_id) from unnest(v_matches) as matches(match_id)
          where nullif(btrim(match_id), '') is not null) <> v_expected
     or v_draw.bracket->'thirdPlace'->>'id' is distinct from 'THIRD-1'
     or not ('R2-1' = any(v_matches)) then
    return jsonb_build_object('ready_for_approval', false, 'reason', 'bracket_result_mismatch');
  end if;

  select count(*) filter (where match_id = any(v_matches)
      and ((score_a between 5 and 7 and score_b between 0 and 4) or (score_b between 5 and 7 and score_a between 0 and 4))),
      jsonb_agg(jsonb_build_array(match_id, score_a, score_b, version) order by match_id)
    into v_matched, v_scores from public.plato_land_series4_knockout_scores;
  if v_matched <> v_expected or jsonb_array_length(v_scores) is distinct from v_expected then
    return jsonb_build_object('ready_for_approval', false, 'reason', 'knockout_results_incomplete',
      'matched_knockout', v_matched, 'expected_knockout', v_expected);
  end if;
  return jsonb_build_object('ready_for_approval', true, 'reason', 'verify_final_approval',
    'matched_knockout', v_matched, 'expected_knockout', v_expected,
    'source_fingerprint', 'series4:' || md5(jsonb_build_array(v_draw.bracket, v_group_source, v_scores)::text));
end;
$function$;

