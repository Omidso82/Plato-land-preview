begin;

-- Public Series 4 projections resolve historical aliases to each player's current Plato ID.
-- Group snapshot entries are de-duplicated after resolution so old case variants do not
-- appear as extra competitors in standings.
create or replace function public.plato_temp_public_series4_active()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  with current_id_map as (
    select old.plato_id_normalized, current.plato_id as current_plato_id
    from public.plato_land_temp_player_id_history old
    join public.plato_land_temp_player_id_history current
      on current.player_id=old.player_id and current.ended_at is null
  )
  select jsonb_build_object(
    'active',true,
    'groups',(select coalesce(jsonb_agg(jsonb_build_object(
      'name',g.value->>'name',
      'players',(select coalesce(jsonb_agg(jsonb_build_object('plato_id',resolved.plato_id) order by resolved.first_position),'[]'::jsonb)
        from (
          select coalesce(m.current_plato_id,p.value->>'plato_id') as plato_id,
                 min(p.ordinality) as first_position
          from jsonb_array_elements(g.value->'players') with ordinality p(value,ordinality)
          left join current_id_map m on m.plato_id_normalized=lower(trim(p.value->>'plato_id'))
          group by coalesce(m.current_plato_id,p.value->>'plato_id')
        ) resolved)
    ) order by g.ordinality),'[]'::jsonb)
      from public.plato_land_series4_seeding_draws d
      cross join lateral jsonb_array_elements(d.groups_snapshot) with ordinality g(value,ordinality)
      where d.event_key='series4'),
    'fixtures',(select coalesce(jsonb_agg(jsonb_build_object(
      'match_id',f.match_id,'match_date',f.match_date,'round_no',f.round_no,'group_name',f.group_name,'match_no',f.match_no,
      'player_a_plato_id',coalesce(a.current_plato_id,f.player_a_plato_id),
      'player_b_plato_id',coalesce(b.current_plato_id,f.player_b_plato_id),
      'result_status',f.result_status,'score_a',f.score_a,'score_b',f.score_b,'updated_at',f.updated_at
    ) order by f.match_date,f.group_name,f.match_no),'[]'::jsonb)
      from public.plato_land_series4_group_match_results f
      left join current_id_map a on a.plato_id_normalized=lower(trim(f.player_a_plato_id))
      left join current_id_map b on b.plato_id_normalized=lower(trim(f.player_b_plato_id))
      where f.event_key='series4'),
    'bracket',(select d.bracket from public.plato_land_series4_knockout_draw d where d.singleton),
    'scores',(select coalesce(jsonb_agg(jsonb_build_object('match_id',s.match_id,'score_a',s.score_a,'score_b',s.score_b) order by s.match_id),'[]'::jsonb)
      from public.plato_land_series4_knockout_scores s),
    'schedule',(select case when s.singleton then jsonb_build_object('dates',s.dates) end from public.plato_land_series4_knockout_schedule s where s.singleton)
  )
  where exists(select 1 from public.plato_land_league_series s
    join public.plato_land_series4_registration_settings r on r.singleton
    where s.series_number=4 and s.league_code='official_backgammon'
      and s.lifecycle_status='started' and r.public_enabled);
$function$;

revoke all on function public.plato_temp_public_series4_active() from public;
grant execute on function public.plato_temp_public_series4_active() to anon,authenticated;

commit;
