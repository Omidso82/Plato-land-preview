-- CM99: expand only the active Series 4 final exact-score choices.
-- The live campaign row is locked and checked against its approved baseline.
-- Existing entries are read for the audit snapshot and are never updated.
do $cm99$
declare
  c public.plato_land_prediction_campaigns%rowtype;
  old_options jsonb := '["_Rz_ | 5-0","ghashang | 5-0","_Rz_ | 5-1","ghashang | 5-1","_Rz_ | 5-2","ghashang | 5-2","_Rz_ | 5-3","ghashang | 5-3","_Rz_ | 5-4","ghashang | 5-4"]'::jsonb;
  new_questions jsonb;
  added_options jsonb;
begin
  select * into c
  from public.plato_land_prediction_campaigns
  where id = '1afedb6b-a6d6-4b7e-9dcf-3398faf95ec4'
  for update;

  if not found or c.event_key <> 'series4' or c.status <> 'published' or not c.is_open then
    raise exception 'CM99 fail-closed: expected active published Series 4 campaign';
  end if;
  if jsonb_array_length(c.questions) <> 1
     or c.questions->0->>'id' <> 'match_knockout_R2-1'
     or c.questions->0->'exactScore'->>'target' <> '5'
     or c.questions->0->'exactScore' ? 'maxScore'
     or c.questions->0->'exactScore'->'players' <> '["_Rz_","ghashang"]'::jsonb
     or c.questions->0->'options' <> old_options then
    raise exception 'CM99 fail-closed: campaign question differs from approved baseline';
  end if;

  select jsonb_agg(format('%s | %s-%s', p.player, w.winner_score, l.loser_score) order by w.winner_score, l.loser_score, p.ordinality)
  into added_options
  from generate_series(6,7) as w(winner_score)
  cross join generate_series(0,4) as l(loser_score)
  cross join unnest(array['_Rz_','ghashang']) with ordinality as p(player, ordinality);

  new_questions := jsonb_set(
    jsonb_set(c.questions, '{0,exactScore,maxScore}', '7'::jsonb, true),
    '{0,options}', old_options || added_options, true
  );

  insert into public.plato_land_prediction_audit_events
    (campaign_id, actor_user_id, action, before_state, after_state, created_at)
  values (
    c.id, null, 'updated',
    jsonb_build_object(
      'operation', 'cm99_expand_series4_final_exact_score_options',
      'campaign', to_jsonb(c),
      'entries_count', (select count(*) from public.plato_land_prediction_entries where campaign_id = c.id)
    ),
    jsonb_set(to_jsonb(c), '{questions}', new_questions, true),
    now()
  );

  update public.plato_land_prediction_campaigns
  set questions = new_questions, updated_at = now()
  where id = c.id;
end
$cm99$;
