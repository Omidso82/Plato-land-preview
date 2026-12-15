-- Enforce canonical tournament visibility on both direct public knockout reads.
create or replace function public.tournament_knockout_public_index()
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select coalesce(jsonb_agg(d.tournament_id order by t.starts_at nulls last,t.created_at desc),'[]'::jsonb)
  from public.tournament_knockout_draws d
  join public.tournaments t on t.id=d.tournament_id
  where t.status in ('published','ongoing','completed')
    and d.locked_at is not null
    and t.platform_settings->>'publicBracket' is distinct from 'false'
    and private.is_tournament_public(t.id);
$function$;
revoke all on function public.tournament_knockout_public_index() from public;
grant execute on function public.tournament_knockout_public_index() to anon, authenticated;

create or replace function public.tournament_knockout_public_bracket(p_tournament_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $function$
  select case when t.id is null or t.status not in ('published','ongoing','completed') or d.locked_at is null or t.platform_settings->>'publicBracket'='false' then null
    else jsonb_build_object(
      'entrant_count',d.draw->'entrant_count',
      'main_round_size',d.draw->'main_round_size',
      'preliminary_count',d.draw->'preliminary_count',
      'bye_count',d.draw->'bye_count',
      'bye_entrants',(
        select coalesce(jsonb_agg(jsonb_build_object('display_name',entrant->>'display_name','plato_id',entrant->>'plato_id')),'[]'::jsonb)
        from jsonb_array_elements(d.draw->'bye_entrants') as byes(entrant)
      ),
      'matches',(
        select coalesce(jsonb_agg(jsonb_build_object(
          'key',m.value->>'key','round',m.value->'round','stage',m.value->>'stage',
          'player_one',jsonb_build_object('display_name',private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'display_name','plato_id',private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'plato_id'),
          'player_two',jsonb_build_object('display_name',private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'display_name','plato_id',private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'plato_id'),
          'score_one',m.value->'score_one','score_two',m.value->'score_two',
          'winner_plato_id',case
            when m.value->>'winner_registration_id' is null then null
            when m.value->>'winner_registration_id'=private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'registration_id'
              then private.resolve_tournament_knockout_slot(m.value->'slot_one',d.draw->'matches')->>'plato_id'
            when m.value->>'winner_registration_id'=private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'registration_id'
              then private.resolve_tournament_knockout_slot(m.value->'slot_two',d.draw->'matches')->>'plato_id'
            else null end
        ) order by (m.value->>'round')::integer,m.ordinality),'[]'::jsonb)
        from jsonb_array_elements(d.draw->'matches') with ordinality as m(value,ordinality)
      )
    ) end
  from public.tournaments t
  left join public.tournament_knockout_draws d on d.tournament_id=t.id
  where t.id=p_tournament_id
    and private.is_tournament_public(t.id);
$function$;
revoke all on function public.tournament_knockout_public_bracket(uuid) from public;
grant execute on function public.tournament_knockout_public_bracket(uuid) to anon, authenticated;
