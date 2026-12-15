-- UI projection only. The existing public bracket RPC remains the visibility
-- gate and source of resolved player identities, scores and winners.
create function public.tournament_public_experience(p_tournament_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'title', t.title,
    'game', t.game_type,
    'description', t.description,
    'rules', t.rules,
    'capacity', t.capacity,
    'prize', coalesce(t.prize_details->>'text', t.prize_details->>'display'),
    'starts_at', t.starts_at,
    'registration_starts_at', t.registration_starts_at,
    'status', t.status,
    'registration_available', coalesce(
      t.status = 'published' and t.registration_open
      and (t.registration_starts_at is null or t.registration_starts_at <= now())
      and (t.registration_ends_at is null or t.registration_ends_at > now())
      and (t.starts_at is null or t.starts_at > now())
      and d.locked_at is null, false),
    'registration_upcoming', coalesce(
      t.status = 'published' and t.registration_open and t.registration_starts_at > now()
      and (t.registration_ends_at is null or t.registration_ends_at > now())
      and (t.starts_at is null or t.starts_at > now())
      and d.locked_at is null, false),
    'bracket', case when projection.bracket is not null then
      jsonb_set(projection.bracket, '{matches}', (
        select coalesce(jsonb_agg(public_match.value || jsonb_build_object(
          'feeders', jsonb_build_array(
            case when stored.value->'slot_one' ? 'source_match' then jsonb_build_object(
              'match_key', stored.value->'slot_one'->>'source_match',
              'outcome', coalesce(stored.value->'slot_one'->>'source_outcome', 'winner')
            ) end,
            case when stored.value->'slot_two' ? 'source_match' then jsonb_build_object(
              'match_key', stored.value->'slot_two'->>'source_match',
              'outcome', coalesce(stored.value->'slot_two'->>'source_outcome', 'winner')
            ) end
          )
        ) order by public_match.ordinality), '[]'::jsonb)
        from jsonb_array_elements(projection.bracket->'matches') with ordinality as public_match(value, ordinality)
        left join lateral (
          select item.value from jsonb_array_elements(d.draw->'matches') as item(value)
          where item.value->>'key' = public_match.value->>'key'
          limit 1
        ) stored on true
      )) end
  )
  from public.tournaments t
  left join public.tournament_knockout_draws d on d.tournament_id = t.id
  cross join lateral (select public.tournament_knockout_public_bracket(t.id) as bracket) projection
  where t.id = p_tournament_id
    and t.status in ('published', 'ongoing', 'completed', 'cancelled')
    and private.is_tournament_public(t.id);
$$;
revoke all on function public.tournament_public_experience(uuid) from public, anon, authenticated;
grant execute on function public.tournament_public_experience(uuid) to anon, authenticated;
