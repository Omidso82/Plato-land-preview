begin;

-- Translate historical Series 4 IDs only at read time. Stored tournament and
-- prediction history remains untouched.
create or replace function private.series4_resolve_current_plato_id(p_plato_id text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select current_id.plato_id
    from public.plato_land_temp_player_id_history old_id
    join public.plato_land_temp_player_id_history current_id
      on current_id.player_id=old_id.player_id and current_id.ended_at is null
    where old_id.plato_id_normalized=lower(trim(p_plato_id))
    order by current_id.assigned_at desc
    limit 1
  ),p_plato_id);
$$;
revoke all on function private.series4_resolve_current_plato_id(text) from public,anon,authenticated;

create or replace function public.plato_temp_public_series4_active()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select jsonb_build_object(
    'active',true,
    'groups',(select coalesce(jsonb_agg(jsonb_build_object(
      'name',g.value->>'name',
      'players',(select coalesce(jsonb_agg(jsonb_build_object('plato_id',resolved.plato_id) order by resolved.first_position),'[]'::jsonb)
        from (
          select private.series4_resolve_current_plato_id(p.value->>'plato_id') as plato_id,
                 min(p.ordinality) as first_position
          from jsonb_array_elements(g.value->'players') with ordinality p(value,ordinality)
          group by private.series4_resolve_current_plato_id(p.value->>'plato_id')
        ) resolved)
    ) order by g.ordinality),'[]'::jsonb)
      from public.plato_land_series4_seeding_draws d
      cross join lateral jsonb_array_elements(d.groups_snapshot) with ordinality g(value,ordinality)
      where d.event_key='series4'),
    'fixtures',(select coalesce(jsonb_agg(jsonb_build_object(
      'match_id',f.match_id,'match_date',f.match_date,'round_no',f.round_no,'group_name',f.group_name,'match_no',f.match_no,
      'player_a_plato_id',private.series4_resolve_current_plato_id(f.player_a_plato_id),
      'player_b_plato_id',private.series4_resolve_current_plato_id(f.player_b_plato_id),
      'result_status',f.result_status,'score_a',f.score_a,'score_b',f.score_b,'updated_at',f.updated_at
    ) order by f.match_date,f.group_name,f.match_no),'[]'::jsonb)
      from public.plato_land_series4_group_match_results f where f.event_key='series4'),
    'bracket',(select case
      when jsonb_typeof(d.bracket->'resolvedSlots')='object' then jsonb_set(d.bracket,'{resolvedSlots}',
        coalesce((select jsonb_object_agg(slot.key,private.series4_resolve_current_plato_id(slot.value))
          from jsonb_each_text(d.bracket->'resolvedSlots') slot),'{}'::jsonb),true)
      else d.bracket end
      from public.plato_land_series4_knockout_draw d where d.singleton),
    'scores',(select coalesce(jsonb_agg(jsonb_build_object('match_id',s.match_id,'score_a',s.score_a,'score_b',s.score_b) order by s.match_id),'[]'::jsonb)
      from public.plato_land_series4_knockout_scores s),
    'schedule',(select case when s.singleton then jsonb_build_object('dates',s.dates) end from public.plato_land_series4_knockout_schedule s where s.singleton)
  )
  where exists(select 1 from public.plato_land_league_series s
    join public.plato_land_series4_registration_settings r on r.singleton
    where s.series_number=4 and s.league_code='official_backgammon'
      and s.lifecycle_status='started' and r.public_enabled);
$function$;

create or replace function public.series4_public_prediction_campaigns()
returns table(id uuid,title text,description text,campaign_type text,status text,is_open boolean,
  opens_at timestamptz,closes_at timestamptz,questions jsonb,prize_rules jsonb,public_config jsonb)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id,c.title,c.description,c.campaign_type,c.status,c.is_open,
    c.opens_at,c.closes_at,
    coalesce((select jsonb_agg(
      (q.item - ARRAY['actualAnswer','actual_answer','answer','answerKey','answer_key',
        'correctAnswer','correct_answer','result','resultValue']::text[]) ||
      case when jsonb_typeof(q.item->'options')='array' then jsonb_build_object('displayOptions',
        (select coalesce(jsonb_agg(to_jsonb(private.series4_resolve_current_plato_id(option.value)) order by option.ordinality),'[]'::jsonb)
         from jsonb_array_elements_text(q.item->'options') with ordinality option(value,ordinality))) else '{}'::jsonb end ||
      case when jsonb_typeof(q.item->'exactScore'->'players')='array' then jsonb_build_object('exactScore',
        q.item->'exactScore' || jsonb_build_object('displayPlayers',
          (select coalesce(jsonb_agg(to_jsonb(private.series4_resolve_current_plato_id(player.value)) order by player.ordinality),'[]'::jsonb)
           from jsonb_array_elements_text(q.item->'exactScore'->'players') with ordinality player(value,ordinality)))) else '{}'::jsonb end
      order by q.ordinality)
      from jsonb_array_elements(coalesce(c.questions,'[]'::jsonb)) with ordinality q(item,ordinality)), '[]'::jsonb),
    c.prize_rules,
    case when c.public_config #>> '{result,status}'='published' then jsonb_build_object('result',
      ((c.public_config->'result')::jsonb - 'winner_plato_ids'::text - 'prize_winner_plato_id'::text) || jsonb_build_object(
        'winner_plato_ids',(select coalesce(jsonb_agg(to_jsonb(private.series4_resolve_current_plato_id(winner.value))),'[]'::jsonb)
          from jsonb_array_elements_text(coalesce(c.public_config->'result'->'winner_plato_ids','[]'::jsonb)) winner(value)),
        'prize_winner_plato_id',case when nullif(c.public_config->'result'->>'prize_winner_plato_id','') is null then ''
          else private.series4_resolve_current_plato_id(c.public_config->'result'->>'prize_winner_plato_id') end
      )) else '{}'::jsonb end
  from public.plato_land_prediction_campaigns c
  where public.series4_public_features_status() and c.event_key='series4'
    and (c.status='published' or (c.status='closed' and c.public_config #>> '{result,status}'='published'))
  order by c.created_at desc;
$$;

revoke all on function public.plato_temp_public_series4_active(),public.series4_public_prediction_campaigns() from public;
grant execute on function public.plato_temp_public_series4_active(),public.series4_public_prediction_campaigns() to anon,authenticated;

commit;
