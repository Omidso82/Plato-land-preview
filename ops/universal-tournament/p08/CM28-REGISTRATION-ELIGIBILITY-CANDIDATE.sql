-- CM28: connect existing guard paths to the single central ledger.
-- Apply after P02/P05, CM27 and CORE-RUNTIME-ACCESS. No live deployment.
begin;
create function private.p02_internal_eligible(p_series uuid,p_plato_id text)
returns boolean language sql stable set search_path='' as $elig$
 select case
   when exists(select from private.p02_external_series where id=p_series)
     then private.p02_external_suspension_status(p_series,p_plato_id)='eligible'
   else exists(select from public.plato_land_league_series s join private.p02_league_game m using(league_code)
       where s.id=p_series and s.series_number>=3 and s.lifecycle_status in ('planned','started'))
     and private.plato_land_check_suspension(p_series,p_plato_id)->>'status' is not distinct from 'eligible'
 end
$elig$;

-- Roster-only projection for the existing limited service. It cannot be used
-- to probe another tournament or an arbitrary Plato ID. Raw tables remain private.
create function private.p02_external_roster_eligible(p_series uuid,p_plato_id text)
returns boolean language sql stable security definer set search_path='' as $roster$
 select coalesce(exists(select from private.p02_registration_config c
  where c.external_series_id=p_series and auth.uid() is not null
   and private.can_manage_tournament_section(c.tournament_id,'registrations')
   and (exists(select from public.registrations r where r.tournament_id=c.tournament_id
          and btrim(r.plato_id) collate pg_catalog."C"=btrim(p_plato_id) collate pg_catalog."C")
      or exists(select from public.registration_members m where m.tournament_id=c.tournament_id
          and btrim(m.plato_id) collate pg_catalog."C"=btrim(p_plato_id) collate pg_catalog."C"))),false)
   and private.p02_external_suspension_status(p_series,p_plato_id)='eligible'
$roster$;

-- Lock the exact target series for admission; ambiguity and closed series deny.
create function private.p02_lock_planned_series(p_tournament uuid)
returns void language plpgsql set search_path='' as $planned$
declare c private.p02_registration_config%rowtype;
begin
 select * into c from private.p02_registration_config where tournament_id=p_tournament;
 if not found then raise exception 'Official series registration is closed' using errcode='55000'; end if;
 if c.external_series_id is not null then
   perform 1 from private.p02_external_series s where s.id=c.external_series_id and s.lifecycle_status='planned'
     and not exists(select from public.plato_land_league_series old where old.id=s.id) for share;
 else
   perform 1 from public.plato_land_league_series s where s.id=c.series_id and s.lifecycle_status='planned' for share;
 end if;
 if not found then raise exception 'Official series registration is closed' using errcode='55000'; end if;
end;
$planned$;

revoke all on function private.p02_internal_eligible(uuid,text),private.p02_external_roster_eligible(uuid,text),
 private.p02_lock_planned_series(uuid) from public,anon,authenticated,service_role;
grant execute on function private.p02_external_roster_eligible(uuid,text) to p08_ir_service;

-- Retain existing invoker legacy path; extra projection only for managed external roster.
create or replace function private.p02_is_eligible(p_series uuid,p_plato_id text)
returns boolean language sql stable set search_path='' as $elig$
 select case when exists(select from public.plato_land_league_series where id=p_series)
   then exists (select 1 from public.plato_land_league_series s
    join private.p02_league_game m on m.league_code=s.league_code
    where s.id=p_series and s.series_number>=3 and s.lifecycle_status in ('planned','started'))
    and private.plato_land_check_suspension(p_series,p_plato_id)->>'status' is not distinct from 'eligible'
   else private.p02_external_roster_eligible(p_series,p_plato_id) end
$elig$;

-- Same per-ID transaction lock as central issuance; check AFTER acquiring it.
create or replace function private.p02_check_eligible(p_series uuid,p_plato_id text)
returns void language plpgsql set search_path='' as $check$
begin
 if nullif(btrim(p_plato_id),'') is null then raise exception 'Registration eligibility check failed' using errcode='42501'; end if;
 if exists(select from private.p02_external_series where id=p_series) then
   perform 1 from private.p02_external_series s where s.id=p_series and s.lifecycle_status in ('planned','started')
      and not exists(select from public.plato_land_league_series old where old.id=s.id) for share;
 else
   perform 1 from public.plato_land_league_series s join private.p02_league_game m using(league_code)
     where s.id=p_series and s.series_number>=3 and s.lifecycle_status in ('planned','started') for share of s;
 end if;
 if not found then raise exception 'Registration eligibility check failed' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('plato_land_eligibility:'||btrim(p_plato_id),0));
 if private.p02_internal_eligible(p_series,p_plato_id) is distinct from true then
   raise exception 'Registration eligibility check failed' using errcode='42501';
 end if;
end;
$check$;

create or replace function private.p02_validate_members(p_tournament uuid, p_registration uuid)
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
  if config.external_series_id is not null and not exists (
    select from public.registration_members m where m.registration_id=p_registration and m.is_captain
      and btrim(m.plato_id) collate pg_catalog."C"=btrim(r.plato_id) collate pg_catalog."C"
  ) then raise exception 'Exact captain Plato ID required' using errcode='42501'; end if;
  for member in select plato_id from public.registration_members where registration_id = p_registration order by plato_id collate pg_catalog."C" loop
    if coalesce(btrim(member.plato_id),'') !~ '^[A-Za-z0-9_-]{1,80}$' then
      raise exception 'Invalid participant ID' using errcode = '22023';
    end if;
    if exists (select 1 from public.registration_members m where m.tournament_id = p_tournament
      and m.registration_id <> p_registration and lower(btrim(m.plato_id)) = lower(btrim(member.plato_id)))
      or exists (select 1 from public.registrations other where other.tournament_id = p_tournament
      and other.id <> p_registration and lower(btrim(other.plato_id)) = lower(btrim(member.plato_id))) then
      raise exception 'Participant already registered' using errcode = '23505';
    end if;
    perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),member.plato_id);
  end loop;
end;
$$;

create or replace function private.p02_registration_guard()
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
  perform private.p02_lock_planned_series(target);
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
    if config.external_series_id is not null and not exists (
      select 1 from public.profiles p where p.id=new.player_id
        and btrim(p.plato_id) collate pg_catalog."C"=btrim(new.plato_id) collate pg_catalog."C"
    ) then raise exception 'Exact profile Plato ID required' using errcode='42501'; end if;
    perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),new.plato_id);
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
      and private.p02_internal_eligible(coalesce(config.series_id,config.external_series_id),r.plato_id)
      and not exists (select 1 from public.registration_members m where m.registration_id = r.id
        and not private.p02_internal_eligible(coalesce(config.series_id,config.external_series_id),m.plato_id))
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

create or replace function private.p02_registration_member_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  target uuid := case when tg_op = 'DELETE' then old.tournament_id else new.tournament_id end;
  parent uuid := case when tg_op = 'DELETE' then old.registration_id else new.registration_id end;
  parent_tournament uuid;
  config private.p02_registration_config%rowtype;
begin
  if tg_op='UPDATE' and exists (
    select 1 from private.p05_member_change_token m where m.registration_id=old.registration_id and m.tx=pg_current_xact_id()
  ) then return new; end if;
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
  if config.external_series_id is not null then
    perform private.p02_lock_planned_series(target);
    if not exists(select from public.tournaments t where t.id=target and t.registration_open and t.status='published') then
      raise exception 'Registration roster is closed' using errcode='55000';
    end if;
  end if;
  perform private.p02_check_eligible(coalesce(config.series_id,config.external_series_id),new.plato_id);
  return new;
end;
$$;

create or replace function private.p05_replace_member(p_tournament uuid,p_registration uuid,p_previous text,p_next text,p_name text,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare
  previous jsonb;
  changed jsonb;
begin
  if auth.uid() is null or not private.has_role(array['owner']) then
    raise exception 'Owner required' using errcode='42501';
  end if;
  if coalesce(btrim(p_next),'') !~ '^[A-Za-z0-9_-]{1,80}$' or length(coalesce(btrim(p_name),'')) not between 1 and 80
     or length(coalesce(btrim(p_reason),'')) not between 1 and 300
     or lower(btrim(p_previous))=lower(btrim(p_next)) then
    raise exception 'Invalid member replacement' using errcode='22023';
  end if;
  perform 1 from public.tournaments t join private.p02_registration_config c on c.tournament_id=t.id
    where t.id=p_tournament and t.status='published' and (t.starts_at is null or t.starts_at>clock_timestamp())
      and c.roster_locked_at is null
      and c.rules#>>'{team,roster_changes}'='replace_member_before_lock'
    for update of t;
  if not found then raise exception 'Member replacement is unavailable' using errcode='55000'; end if;
  perform private.p02_lock_planned_series(p_tournament);
  perform 1 from public.registrations r where r.id=p_registration and r.tournament_id=p_tournament
    and r.registration_type='team' and r.status in ('pending','approved') for update;
  if not found then raise exception 'Team registration is unavailable' using errcode='55000'; end if;
  select to_jsonb(m) into strict previous from public.registration_members m
    where m.registration_id=p_registration and m.plato_id=p_previous and not m.is_captain;
  insert into private.p05_member_change_token values(p_registration,pg_current_xact_id());
  update public.registration_members m set plato_id=btrim(p_next),display_name=btrim(p_name)
    where m.registration_id=p_registration and m.plato_id=p_previous and not m.is_captain
    returning to_jsonb(m) into strict changed;
  delete from private.p05_member_change_token where registration_id=p_registration;
  perform private.p02_validate_members(p_tournament,p_registration);
  insert into private.p05_member_history(registration_id,actor_id,before_member,after_member,reason)
    values(p_registration,auth.uid(),previous,changed,btrim(p_reason));
end;
$$;

create or replace function private.p02_tournament_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  config private.p02_registration_config%rowtype;
begin
  select * into config from private.p02_registration_config where tournament_id = old.id;
  if not found then return new; end if;
  -- CM28 permits only an owner to open a mapped, planned external series.
  -- The candidate is not deployed; the live Edge installation lock remains.
  if config.external_series_id is not null then
    if old.status='draft' and new.status not in ('draft','cancelled','published') then
      raise exception 'External draft must be published before start' using errcode='55000';
    end if;
    if (new.registration_open and not old.registration_open) or (old.status='draft' and new.status='published') then
      if auth.uid() is null or not private.has_role(array['owner']) or new.status<>'published' then
        raise exception 'Owner required to open external registration' using errcode='42501';
      end if;
      perform private.p02_lock_planned_series(old.id);
    end if;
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
commit;
