-- Review only. Explicit owner publication of a sanitized P01 read model.
begin;
create table private.p06_publication (
  tournament_id uuid primary key references public.tournaments(id),
  revision integer not null check (revision > 0),
  document jsonb not null,
  active boolean not null default true,
  published_by uuid not null,
  published_at timestamptz not null default clock_timestamp()
);
create table private.p06_delivery (
  tournament_id uuid not null references private.p06_publication(tournament_id),
  revision integer not null,
  template text not null,
  part integer not null,
  actor_id uuid not null,
  state text not null check (state in ('reserved','sent','unconfirmed')),
  created_at timestamptz not null default clock_timestamp(),
  primary key (tournament_id, revision, template, part)
);
alter table private.p06_publication enable row level security;
alter table private.p06_delivery enable row level security;
revoke all on private.p06_publication,private.p06_delivery from public,anon,authenticated,service_role;
-- The legacy raw read paths remain available only for legacy events.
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
    and private.is_tournament_public(t.id)
    and not exists(select 1 from private.p02_registration_config c where c.tournament_id=t.id);
$function$;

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
    and private.is_tournament_public(t.id)
    and not exists(select 1 from private.p02_registration_config c where c.tournament_id=t.id);
$function$;

create function private.p06_can_read_raw(p_event uuid, p_sections text[])
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists(select 1 from private.p02_registration_config c where c.tournament_id=p_event)
    or (auth.uid() is not null and exists(
      select 1 from unnest(p_sections) as section
      where private.can_manage_tournament_section(p_event,section)
    ))
$$;
revoke all on function private.p06_can_read_raw(uuid,text[]) from public;
grant execute on function private.p06_can_read_raw(uuid,text[]) to anon,authenticated;

create policy p06_registration_raw_read on public.registrations as restrictive for select to anon,authenticated
  using (player_id=auth.uid() or private.p06_can_read_raw(tournament_id,array['registrations','groups','schedule','results']));
create policy p06_member_raw_read on public.registration_members as restrictive for select to anon,authenticated
  using (private.p06_can_read_raw(tournament_id,array['registrations','groups','schedule','results'])
    or exists(select 1 from public.registrations r where r.id=registration_members.registration_id and r.tournament_id=registration_members.tournament_id and r.player_id=auth.uid()));
create policy p06_match_raw_read on public.matches as restrictive for select to anon,authenticated
  using (private.p06_can_read_raw(tournament_id,array['groups','schedule','results']));
create policy p06_result_raw_read on public.tournament_results as restrictive for select to anon,authenticated
  using (private.p06_can_read_raw(tournament_id,array['results']));
commit;
