-- Review candidate only. Kept outside supabase/migrations pending ledger reconciliation.
begin;

create function private.p02_rule_integer(value jsonb, minimum integer, maximum integer)
returns boolean language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(value) = 'number' then
    (value::numeric between minimum and maximum) and trunc(value::numeric) = value::numeric
    else false end
$$;

create function private.p02_score_rule_valid(score jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select case when private.p02_rule_integer(score->'min',0,999)
    and private.p02_rule_integer(score->'max',0,999) then coalesce(
      private.p02_rule_integer(score->'winner_min',(score->>'min')::numeric::int,(score->>'max')::numeric::int)
      and private.p02_rule_integer(score->'loser_max',(score->>'min')::numeric::int,(score->>'max')::numeric::int)
      and jsonb_typeof(score->'allow_draw') = 'boolean'
      and score->>'winner_method' in ('score','tiebreak')
      and score->>'no_show' in ('forfeit','double_no_show','manual_review'), false)
    else false end
$$;

create function private.p02_rules_valid(r jsonb)
returns boolean language sql immutable strict set search_path = '' as $$
  select coalesce(
    jsonb_typeof(r) = 'object'
    and r->'schema_version' = '1'::jsonb
    and private.p02_rule_integer(r->'rules_revision',1,2147483647)
    and jsonb_typeof(r->'game_code') = 'string'
    and r->>'game_code' ~ '^[a-z][a-z0-9_]{0,31}$'
    and r->>'capacity_unit' in ('players','teams')
    and r->>'seeding' in ('random','ranked')
    and jsonb_typeof(r#>'{knockout,third_place}') = 'boolean'
    and jsonb_typeof(r#>'{knockout,allow_bye}') = 'boolean'
    and private.p02_score_rule_valid(r#>'{knockout,score}')
    and case when jsonb_typeof(r#>'{knockout,stage_scores}') = 'object' then not exists (
      select 1 from jsonb_each(r#>'{knockout,stage_scores}') as stage
      where stage.key not in ('preliminary','round','final','third_place')
         or not private.p02_score_rule_valid(stage.value)
    ) else false end
    and case r->>'format'
      when 'knockout_only' then not r ? 'group'
      when 'groups_knockout' then
        private.p02_score_rule_valid(r#>'{group,score}')
        and r#>>'{group,unresolved_tie}' in ('hold','playoff','owner_review')
        and case when private.p02_rule_integer(r#>'{group,size}',2,64)
          then private.p02_rule_integer(r#>'{group,qualifiers}',1,(r#>>'{group,size}')::numeric::int - 1)
          else false end
        and r#>'{group,legs}' in ('1'::jsonb,'2'::jsonb)
        and private.p02_rule_integer(r#>'{group,points,win}',0,100)
        and private.p02_rule_integer(r#>'{group,points,draw}',0,100)
        and private.p02_rule_integer(r#>'{group,points,loss}',0,100)
        and case when jsonb_typeof(r#>'{group,tie_breakers}') = 'array' then (
          select count(*) = count(distinct value)
            and coalesce(bool_and(value in ('"score_difference"'::jsonb,'"score_for"'::jsonb,'"head_to_head"'::jsonb)),true)
          from jsonb_array_elements(r#>'{group,tie_breakers}')
        ) else false end
      else false end, false);
$$;

-- Server-managed allowlist. It does not create official series or change
-- the central suspension service's minimum eligible series number.
create table private.p02_league_game (
  league_code text primary key check (league_code ~ '^[a-z][a-z0-9_]{0,63}$'),
  game_code text not null unique check (game_code ~ '^[a-z][a-z0-9_]{0,31}$'),
  check (league_code = 'official_' || game_code),
  suspension_source_min integer generated always as (case when game_code='backgammon' then 3 else 1 end) stored,
  suspension_next_series integer generated always as (2) stored,
  game_label text not null check (btrim(game_label) <> ''),
  game_aliases text[] not null default '{}'
);
insert into private.p02_league_game(league_code,game_code,game_label,game_aliases) values
  ('official_backgammon','backgammon','تخته‌نرد',array['تخته نرد','تختهنرد']),
  ('official_mench','mench','منچ',array['ludo']),
  ('official_football','football','فوتبال',array['soccer']);
alter table private.p02_league_game enable row level security;
revoke all on private.p02_league_game from public, anon, authenticated, service_role;

-- One policy for every approved catalog game, including games added later.
-- Legacy backgammon retains its historical minimum. Targets are numbers, so
-- the next two series need not exist yet. No runtime issuance/access grant.
create function private.p02_suspension_target_numbers(p_league_code text,p_source_number integer)
returns integer[] language sql stable set search_path = '' as $$
  select case when p_source_number between m.suspension_source_min and 2147483647-m.suspension_next_series
    then array[p_source_number+1,p_source_number+m.suspension_next_series] end
  from private.p02_league_game m where m.league_code=p_league_code
$$;
revoke all on function private.p02_suspension_target_numbers(text,integer) from public,anon,authenticated,service_role;

-- Independent official identity for non-backgammon events. No changes to the
-- old league table, numbering, suspension policy, registrations or lifecycle.
-- Provisioning is intentionally offline/owner-approved; no runtime write grant.
create table private.p02_external_series (
  id uuid primary key default gen_random_uuid(),
  league_code text not null references private.p02_league_game(league_code)
    check (league_code <> 'official_backgammon'),
  series_number integer not null check (series_number > 0),
  series_name text not null check (length(btrim(series_name)) between 1 and 160),
  lifecycle_status text not null check (lifecycle_status in ('planned','started','completed','archived','cancelled')),
  unique (league_code,series_number)
);
alter table private.p02_external_series enable row level security;
revoke all on private.p02_external_series from public, anon, authenticated, service_role;

-- An inventory link is deliberately separate from activation. Existing readers,
-- writers, registrations, draws, results and history continue on their original path.
create table private.p02_legacy_tournament_link (
  tournament_id uuid primary key references public.tournaments(id),
  series_id uuid unique references public.plato_land_league_series(id),
  external_series_id uuid unique references private.p02_external_series(id),
  check (num_nonnulls(series_id,external_series_id)=1),
  linked_by uuid not null,
  linked_at timestamptz not null default clock_timestamp()
);
alter table private.p02_legacy_tournament_link enable row level security;
revoke all on private.p02_legacy_tournament_link from public, anon, authenticated, service_role;

create function private.p02_game_matches(tournament_game text, mapping private.p02_league_game)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(lower(btrim(tournament_game)) in (mapping.game_code, lower(mapping.game_label))
    or lower(btrim(tournament_game)) = any(mapping.game_aliases),false)
$$;

create table private.p02_registration_config (
  tournament_id uuid primary key references public.tournaments(id),
  series_id uuid unique references public.plato_land_league_series(id),
  external_series_id uuid unique references private.p02_external_series(id),
  check (num_nonnulls(series_id,external_series_id)=1),
  rules jsonb not null check (private.p02_rules_valid(rules)),
  roster_locked_at timestamptz
);
alter table private.p02_registration_config enable row level security;
revoke all on private.p02_registration_config from public, anon, authenticated, service_role;

-- Return only owner-facing draft metadata; no direct runtime table grant.
create function private.p02_external_draft_series()
returns table(id uuid,series_number integer,league_code text,game_code text,game_label text)
language sql stable security definer set search_path='' as $catalog$
 select s.id,s.series_number,s.league_code,m.game_code,m.game_label
 from private.p02_external_series s join private.p02_league_game m using(league_code)
 where auth.uid() is not null and private.has_role(array['owner'])
   and s.lifecycle_status='planned'
   and not exists(select from public.plato_land_league_series old where old.id=s.id)
   and not exists(select from private.p02_registration_config c where c.external_series_id=s.id)
   and not exists(select from private.p02_legacy_tournament_link l where l.external_series_id=s.id)
$catalog$;
revoke all on function private.p02_external_draft_series() from public,anon,authenticated,service_role;

create function public.p02_activate_registration(p_tournament_id uuid, p_series_id uuid, p_rules jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t public.tournaments%rowtype;
  mapping private.p02_league_game%rowtype;
  is_external boolean:=false;
begin
  if auth.uid() is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Owner required' using errcode = '42501';
  end if;
  select * into t from public.tournaments where id = p_tournament_id for update;
  if not found then raise exception 'Tournament not found' using errcode = '55000'; end if;
  if exists(select from public.plato_land_league_series where id=p_series_id)
     and exists(select from private.p02_external_series where id=p_series_id) then
    raise exception 'Ambiguous series identity' using errcode='55000';
  end if;
  select m.* into mapping from public.plato_land_league_series s
    join private.p02_league_game m on m.league_code=s.league_code
    where s.id=p_series_id and s.series_number>=3 and s.lifecycle_status='planned'
      and s.registration_source_table is null and s.registration_source_key is null
    for update of s;
  if not found then
    select m.* into mapping from private.p02_external_series s
      join private.p02_league_game m on m.league_code=s.league_code
      where s.id=p_series_id and s.lifecycle_status='planned'
      for update of s;
    is_external:=found;
  end if;
  if not found or t.status <> 'draft' or t.registration_open
     or exists (select 1 from public.registrations where tournament_id = p_tournament_id)
     or exists (select 1 from public.tournament_knockout_draws where tournament_id = p_tournament_id)
     or exists (select 1 from public.matches where tournament_id=p_tournament_id)
     or exists (select 1 from public.tournament_results where tournament_id=p_tournament_id)
     or exists (select 1 from private.p02_legacy_tournament_link where tournament_id=p_tournament_id or series_id=p_series_id or external_series_id=p_series_id)
     or p_rules->>'game_code' is distinct from mapping.game_code
     or p_rules->>'capacity_unit' is distinct from coalesce(t.platform_settings->>'capacity_unit','players')
     or p_rules->>'format' is distinct from t.platform_settings->>'progression'
     or not private.p02_game_matches(t.game_type,mapping) then
    raise exception 'Tournament or official series cannot opt in' using errcode = '55000';
  end if;
  if is_external then
    insert into private.p02_registration_config(tournament_id,external_series_id,rules)
    values (p_tournament_id,p_series_id,p_rules);
  else
    insert into private.p02_registration_config(tournament_id,series_id,rules)
    values (p_tournament_id,p_series_id,p_rules);
  end if;
end;
$$;

create function public.p02_link_legacy_tournament(p_tournament_id uuid, p_series_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t public.tournaments%rowtype;
  mapping private.p02_league_game%rowtype;
  is_external boolean:=false;
begin
  if auth.uid() is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Owner required' using errcode = '42501';
  end if;
  select * into t from public.tournaments where id=p_tournament_id for update;
  if not found then raise exception 'Tournament not found' using errcode = '55000'; end if;
  if exists(select from public.plato_land_league_series where id=p_series_id)
     and exists(select from private.p02_external_series where id=p_series_id) then
    raise exception 'Ambiguous series identity' using errcode='55000';
  end if;
  select m.* into mapping from public.plato_land_league_series s
    join private.p02_league_game m on m.league_code=s.league_code
    where s.id=p_series_id and s.lifecycle_status<>'cancelled'
      and s.registration_source_table is null and s.registration_source_key is null
    for update of s;
  if not found then
    select m.* into mapping from private.p02_external_series s
      join private.p02_league_game m on m.league_code=s.league_code
      where s.id=p_series_id and s.lifecycle_status<>'cancelled'
      for update of s;
    is_external:=found;
  end if;
  if not found or t.status not in ('published','ongoing','completed')
    or not private.p02_game_matches(t.game_type,mapping)
    or exists(select 1 from private.p02_registration_config where tournament_id=p_tournament_id or series_id=p_series_id or external_series_id=p_series_id)
    or not (exists(select 1 from public.registrations where tournament_id=p_tournament_id)
         or exists(select 1 from public.tournament_knockout_draws where tournament_id=p_tournament_id)
         or exists(select 1 from public.matches where tournament_id=p_tournament_id)
         or exists(select 1 from public.tournament_results where tournament_id=p_tournament_id)) then
    raise exception 'Legacy tournament or official series cannot be linked' using errcode = '55000';
  end if;
  if is_external then
    insert into private.p02_legacy_tournament_link(tournament_id,external_series_id,linked_by)
    values(p_tournament_id,p_series_id,auth.uid());
  else
    insert into private.p02_legacy_tournament_link(tournament_id,series_id,linked_by)
    values(p_tournament_id,p_series_id,auth.uid());
  end if;
end;
$$;
revoke all on function private.p02_game_matches(text,private.p02_league_game) from public, anon, authenticated, service_role;
revoke all on function public.p02_link_legacy_tournament(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.p02_link_legacy_tournament(uuid,uuid) to authenticated;

create function private.p02_is_eligible(p_series uuid, p_plato_id text)
returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from public.plato_land_league_series s
    join private.p02_league_game m on m.league_code=s.league_code
    where s.id=p_series and s.series_number>=3 and s.lifecycle_status in ('planned','started'))
    and private.plato_land_check_suspension(p_series,p_plato_id)->>'status' is not distinct from 'eligible'
$$;

create function private.p02_check_eligible(p_series uuid, p_plato_id text)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from public.plato_land_league_series s
    join private.p02_league_game m on m.league_code=s.league_code
    where s.id=p_series and s.series_number>=3 and s.lifecycle_status in ('planned','started')
  for share of s;
  if not found or not private.p02_is_eligible(p_series,p_plato_id) then
    raise exception 'Registration eligibility check failed' using errcode = '42501';
  end if;
end;
$$;

create function private.p02_validate_members(p_tournament uuid, p_registration uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  r public.registrations%rowtype;
  config private.p02_registration_config%rowtype;
  member record;
  member_count integer;
  captain_count integer;
begin
  select * into config from private.p02_registration_config where tournament_id = p_tournament;
  if not found then return; end if;
  select * into r from public.registrations where id = p_registration and tournament_id = p_tournament;
  if not found then return; end if;
  select count(*), count(*) filter (where is_captain and lower(btrim(plato_id)) = lower(btrim(r.plato_id)))
    into member_count,captain_count
  from public.registration_members where registration_id = p_registration and tournament_id = p_tournament;
  if captain_count <> 1
     or member_count <> (case when r.registration_type = 'individual' then 1
          else coalesce((select (platform_settings->>'teamSize')::int from public.tournaments where id=p_tournament),0) end)
     or exists (select 1 from public.registration_members where registration_id = p_registration
       group by lower(btrim(plato_id)) having count(*) > 1)
     or exists (select 1 from public.registration_members where registration_id = p_registration
       and tournament_id is distinct from p_tournament) then
    raise exception 'Invalid registration roster' using errcode = '22023';
  end if;
  for member in select plato_id from public.registration_members where registration_id = p_registration loop
    if coalesce(btrim(member.plato_id),'') !~ '^[A-Za-z0-9_-]{1,80}$' then
      raise exception 'Invalid participant ID' using errcode = '22023';
    end if;
    if exists (select 1 from public.registration_members m where m.tournament_id = p_tournament
      and m.registration_id <> p_registration and lower(btrim(m.plato_id)) = lower(btrim(member.plato_id)))
      or exists (select 1 from public.registrations other where other.tournament_id = p_tournament
      and other.id <> p_registration and lower(btrim(other.plato_id)) = lower(btrim(member.plato_id))) then
      raise exception 'Participant already registered' using errcode = '23505';
    end if;
    perform private.p02_check_eligible(config.series_id,member.plato_id);
  end loop;
end;
$$;

create function private.p02_registration_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  t public.tournaments%rowtype;
  config private.p02_registration_config%rowtype;
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  first_reserve uuid;
  first_eligible uuid;
begin
  if tg_op = 'UPDATE' and new.tournament_id is distinct from old.tournament_id
     and exists (select 1 from private.p02_registration_config where tournament_id = old.tournament_id) then
    raise exception 'Registration cannot move between tournaments' using errcode = '55000';
  end if;
  select * into config from private.p02_registration_config where tournament_id = target;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  -- Review locks a registration first. Fail with a retryable error instead of waiting
  -- behind a conflicting tournament-level operation while holding that row.
  select * into t from public.tournaments where id = target for update nowait;
  select * into config from private.p02_registration_config where tournament_id = target;
  if auth.uid() is null or config.roster_locked_at is not null
     or t.status <> 'published' or (t.starts_at is not null and t.starts_at <= clock_timestamp())
     or exists (select 1 from public.tournament_knockout_draws where tournament_id = target) then
    raise exception 'Registration roster is closed' using errcode = '55000';
  end if;
  perform 1 from public.plato_land_league_series where id = config.series_id and lifecycle_status = 'planned' for share;
  if not found then raise exception 'Official series registration is closed' using errcode = '55000'; end if;
  if tg_op = 'DELETE' then
    raise exception 'Use registration review to preserve roster history' using errcode = '55000';
  elsif tg_op = 'INSERT' then
    if new.player_id is distinct from auth.uid() or new.status is distinct from 'pending'
       or coalesce(new.slot_count,1) <> 1
       or new.registration_type is distinct from (case config.rules->>'capacity_unit'
           when 'teams' then 'team' else 'individual' end) then
      raise exception 'Invalid registration for opted-in tournament' using errcode = '22023';
    end if;
    if exists(select 1 from public.registrations where tournament_id = target and player_id = new.player_id) then
      raise exception 'Account already registered' using errcode = '23505';
    end if;
    perform private.p02_check_eligible(config.series_id,new.plato_id);
    return new; -- The existing reserve trigger assigns the single player/team slot.
  end if;
  if not private.can_manage_tournament_section(target,'registrations') then
    raise exception 'Registration manager required' using errcode = '42501';
  end if;
  if (to_jsonb(new) - array['status','is_reserve','reserve_position'])
      is distinct from (to_jsonb(old) - array['status','is_reserve','reserve_position'])
     or old.status <> 'pending'
     or new.status not in ('pending','approved','rejected')
     or (not old.is_reserve and new.is_reserve)
     or (new.is_reserve and new.status = 'approved')
     or (new.is_reserve is not distinct from old.is_reserve and new.reserve_position is distinct from old.reserve_position) then
    raise exception 'Invalid registration review transition' using errcode = '55000';
  end if;
  if old.is_reserve and not new.is_reserve then
    select id into first_reserve from public.registrations where tournament_id = target
      and is_reserve and status = 'pending' order by reserve_position nulls last, created_at, id limit 1;
    if new.reserve_position is not null
       or new.status <> 'pending'
       or (t.capacity is not null and (select coalesce(sum(slot_count),0) from public.registrations
         where tournament_id = target and status in ('pending','approved','registered') and not is_reserve) >= t.capacity) then
      raise exception 'Reserve order or capacity blocked promotion' using errcode = '55000';
    end if;
    select r.id into first_eligible from public.registrations r where r.tournament_id = target
      and r.is_reserve and r.status = 'pending'
      and private.p02_is_eligible(config.series_id,r.plato_id)
      and not exists (select 1 from public.registration_members m where m.registration_id = r.id
        and not private.p02_is_eligible(config.series_id,m.plato_id))
      order by r.reserve_position nulls last,r.created_at,r.id limit 1;
    if first_eligible is distinct from old.id then
      if first_reserve is distinct from old.id then
        raise exception 'Reserve order blocked promotion' using errcode = '55000';
      end if;
      -- The legacy review RPC attempts the head after rejecting a main entry.
      -- Retain skipped rows and positions. The nested update reuses this guard.
      if first_eligible is not null then
        update public.registrations set is_reserve=false,reserve_position=null where id=first_eligible;
      end if;
      return null;
    end if;
  end if;
  if new.status = 'approved' or (old.is_reserve and not new.is_reserve) then
    perform private.p02_validate_members(target,old.id);
  end if;
  return new;
end;
$$;

create trigger p02_registration_guard before insert or update or delete on public.registrations
for each row execute function private.p02_registration_guard();

create function private.p02_registration_member_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  parent uuid := case when tg_op = 'DELETE' then old.registration_id else new.registration_id end;
  parent_tournament uuid;
  config private.p02_registration_config%rowtype;
begin
  select tournament_id into parent_tournament from public.registrations where id = parent;
  if tg_op = 'UPDATE' and exists (select 1 from private.p02_registration_config where tournament_id = old.tournament_id) then
    raise exception 'Registration members cannot be edited' using errcode = '55000';
  end if;
  select * into config from private.p02_registration_config where tournament_id in (target,parent_tournament) limit 1;
  if not found then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  perform 1 from public.tournaments where id = target for update nowait;
  select * into config from private.p02_registration_config where tournament_id = target;
  if tg_op <> 'INSERT' or target is distinct from parent_tournament or config.roster_locked_at is not null
     or not exists (select 1 from public.registrations where id = parent and player_id = auth.uid() and status = 'pending') then
    raise exception 'Registration member change denied' using errcode = '42501';
  end if;
  perform private.p02_check_eligible(config.series_id,new.plato_id);
  return new;
end;
$$;
create trigger p02_registration_member_guard before insert or update or delete on public.registration_members
for each row execute function private.p02_registration_member_guard();

create function private.p02_registration_check_at_commit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'registrations' then
    perform private.p02_validate_members(new.tournament_id,new.id);
  else
    perform private.p02_validate_members(new.tournament_id,new.registration_id);
  end if;
  return null;
end;
$$;
create constraint trigger p02_registration_check after insert on public.registrations
deferrable initially deferred for each row execute function private.p02_registration_check_at_commit();
create constraint trigger p02_registration_members_check after insert on public.registration_members
deferrable initially deferred for each row execute function private.p02_registration_check_at_commit();

create function private.p02_tournament_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  config private.p02_registration_config%rowtype;
begin
  select * into config from private.p02_registration_config where tournament_id = old.id;
  if not found then return new; end if;
  -- Draft configuration is permitted; unknown eligibility policy must never
  -- become live admission or publication (including writes outside the API).
  if config.external_series_id is not null
     and (new.registration_open or new.status not in ('draft','cancelled')) then
    raise exception 'External registration eligibility policy not approved' using errcode='55000';
  end if;
  if (config.roster_locked_at is not null and new.registration_open)
     or new.capacity is distinct from old.capacity
     or new.game_type is distinct from old.game_type
     or exists (select 1 from unnest(array['capacity_unit','progression','participation','teamSize',
        'reserve_enabled','reserve_close_days_before']) key
        where new.platform_settings->key is distinct from old.platform_settings->key) then
    raise exception 'Opted-in tournament settings are locked' using errcode = '55000';
  end if;
  return new;
end;
$$;
create trigger p02_tournament_guard before update on public.tournaments
for each row execute function private.p02_tournament_guard();

create function public.p02_lock_registration_roster(p_tournament_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Owner required' using errcode = '42501';
  end if;
  perform 1 from public.tournaments where id = p_tournament_id and status = 'published' for update;
  if not found then raise exception 'Published tournament required' using errcode = '55000'; end if;
  if exists (select 1 from public.registrations where tournament_id=p_tournament_id
      and status='pending' and not is_reserve) then
    raise exception 'Resolve pending main roster registrations before locking' using errcode = '55000';
  end if;
  perform private.p02_validate_members(p_tournament_id,id) from public.registrations
    where tournament_id=p_tournament_id and status in ('approved','registered') and not is_reserve;
  update private.p02_registration_config set roster_locked_at = clock_timestamp()
    where tournament_id = p_tournament_id and roster_locked_at is null;
  if not found then raise exception 'Opted-in unlocked roster required' using errcode = '55000'; end if;
  update public.tournaments set registration_open = false where id = p_tournament_id;
end;
$$;

revoke all on function private.p02_rule_integer(jsonb,integer,integer), private.p02_score_rule_valid(jsonb), private.p02_rules_valid(jsonb), private.p02_is_eligible(uuid,text), private.p02_check_eligible(uuid,text),
 private.p02_validate_members(uuid,uuid), private.p02_registration_guard(),
 private.p02_registration_member_guard(), private.p02_registration_check_at_commit(), private.p02_tournament_guard()
 from public, anon, authenticated, service_role;
revoke all on function public.p02_activate_registration(uuid,uuid,jsonb), public.p02_lock_registration_roster(uuid)
 from public, anon, authenticated, service_role;
grant execute on function public.p02_activate_registration(uuid,uuid,jsonb), public.p02_lock_registration_roster(uuid)
 to authenticated;

commit;
