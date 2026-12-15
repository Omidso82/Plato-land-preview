-- Review candidate only. Kept outside supabase/migrations pending ledger reconciliation.
begin;

create function private.p02_rules_valid(r jsonb)
returns boolean language sql immutable strict set search_path = '' as $$
  select coalesce(
    jsonb_typeof(r) = 'object'
    and r->'schema_version' = '1'::jsonb
    and jsonb_typeof(r->'rules_revision') = 'number'
    and r->>'rules_revision' ~ '^[1-9][0-9]{0,9}$'
    and (r->>'rules_revision')::numeric <= 2147483647
    and jsonb_typeof(r->'game_code') = 'string'
    and r->>'game_code' ~ '^[a-z][a-z0-9_]{0,31}$'
    and r->>'capacity_unit' in ('players','teams')
    and r->>'seeding' in ('random','ranked')
    and jsonb_typeof(r#>'{knockout,third_place}') = 'boolean'
    and jsonb_typeof(r#>'{knockout,allow_bye}') = 'boolean'
    and case r->>'format'
      when 'knockout_only' then not r ? 'group'
      when 'groups_knockout' then
        jsonb_typeof(r->'group') = 'object'
        and case when jsonb_typeof(r#>'{group,size}') = 'number'
          and jsonb_typeof(r#>'{group,qualifiers}') = 'number'
          and r#>>'{group,size}' ~ '^[0-9]{1,2}$'
          and r#>>'{group,qualifiers}' ~ '^[0-9]{1,2}$'
        then (r#>>'{group,size}')::int between 2 and 64
          and (r#>>'{group,qualifiers}')::int between 1 and (r#>>'{group,size}')::int - 1
        else false end
        and r#>'{group,legs}' in ('1'::jsonb,'2'::jsonb)
        and not exists (
          select 1 from unnest(array['win','draw','loss']) as key
          where jsonb_typeof(r->'group'->'points'->key) is distinct from 'number'
             or r->'group'->'points'->>key !~ '^(0|[1-9][0-9]?|100)$'
        )
        and case when jsonb_typeof(r#>'{group,tie_breakers}') = 'array' then (
          select count(*) = count(distinct value)
            and coalesce(bool_and(value in ('"score_difference"'::jsonb,'"score_for"'::jsonb,'"head_to_head"'::jsonb)),true)
          from jsonb_array_elements(r#>'{group,tie_breakers}')
        ) else false end
      else false end, false);
$$;

create table private.p02_registration_config (
  tournament_id uuid primary key references public.tournaments(id),
  series_id uuid not null unique references public.plato_land_league_series(id),
  rules jsonb not null check (private.p02_rules_valid(rules)),
  roster_locked_at timestamptz
);
alter table private.p02_registration_config enable row level security;
revoke all on private.p02_registration_config from public, anon, authenticated, service_role;

create function public.p02_activate_registration(p_tournament_id uuid, p_series_id uuid, p_rules jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t public.tournaments%rowtype;
begin
  if auth.uid() is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Owner required' using errcode = '42501';
  end if;
  select * into t from public.tournaments where id = p_tournament_id for update;
  if not found or t.status <> 'draft' or t.registration_open
     or exists (select 1 from public.registrations where tournament_id = p_tournament_id)
     or exists (select 1 from public.tournament_knockout_draws where tournament_id = p_tournament_id)
     or not exists (select 1 from public.plato_land_league_series where id = p_series_id
         and league_code = 'official_backgammon' and series_number >= 3 and lifecycle_status = 'planned'
         and registration_source_table is null and registration_source_key is null)
     or p_rules->>'game_code' is distinct from 'backgammon'
     or p_rules->>'capacity_unit' is distinct from coalesce(t.platform_settings->>'capacity_unit','players')
     or p_rules->>'format' is distinct from t.platform_settings->>'progression'
     or coalesce(t.game_type,'') !~* '(backgammon|تخته.?نرد)' then
    raise exception 'Tournament or official series cannot opt in' using errcode = '55000';
  end if;
  insert into private.p02_registration_config(tournament_id,series_id,rules)
  values (p_tournament_id,p_series_id,p_rules);
end;
$$;

create function private.p02_check_eligible(p_series uuid, p_plato_id text)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from public.plato_land_league_series where id = p_series
    and league_code = 'official_backgammon' and series_number >= 3 and lifecycle_status = 'planned'
  for share;
  if not found or private.plato_land_check_suspension(p_series,p_plato_id)->>'status' is distinct from 'eligible' then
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
    if first_reserve is distinct from old.id or new.reserve_position is not null
       or new.status <> 'pending'
       or (t.capacity is not null and (select coalesce(sum(slot_count),0) from public.registrations
         where tournament_id = target and status in ('pending','approved','registered') and not is_reserve) >= t.capacity) then
      raise exception 'Reserve order or capacity blocked promotion' using errcode = '55000';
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

revoke all on function private.p02_rules_valid(jsonb), private.p02_check_eligible(uuid,text),
 private.p02_validate_members(uuid,uuid), private.p02_registration_guard(),
 private.p02_registration_member_guard(), private.p02_registration_check_at_commit(), private.p02_tournament_guard()
 from public, anon, authenticated, service_role;
revoke all on function public.p02_activate_registration(uuid,uuid,jsonb), public.p02_lock_registration_roster(uuid)
 from public, anon, authenticated, service_role;
grant execute on function public.p02_activate_registration(uuid,uuid,jsonb), public.p02_lock_registration_roster(uuid)
 to authenticated;

commit;
