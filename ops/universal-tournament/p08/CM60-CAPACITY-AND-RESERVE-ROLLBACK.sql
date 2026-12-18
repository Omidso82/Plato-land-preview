-- CM60 rollback: restore the verified pre-change Production definitions; preserve all registration data.
begin;
drop trigger if exists p02_capacity_promote on public.tournaments;
drop trigger if exists p02_withdrawal_promote on public.registrations;
drop function if exists private.p02_capacity_promote_trigger();
drop function if exists private.p02_withdrawal_promote_trigger();
drop function if exists private.p02_resize_capacity(uuid,integer,integer);
drop function if exists private.p02_record_withdrawal(uuid,uuid);
drop function if exists private.p02_fill_capacity_reserves(uuid);
CREATE OR REPLACE FUNCTION private.p02_tournament_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  config private.p02_registration_config%rowtype;
  series_status text;
  archived_before boolean;
  archived_after boolean;
  bracket jsonb;
begin
  select * into config from private.p02_registration_config where tournament_id = old.id;
  if not found then return new; end if;
  -- Only opted-in external series. Existing legacy status semantics stay unchanged.
  if config.external_series_id is not null then
    -- Lock in the tournament transaction; use NOWAIT because central case
    -- issuance sometimes locks the series before the tournament.
    select lifecycle_status into series_status from private.p02_external_series
      where id=config.external_series_id
        and not exists(select from public.plato_land_league_series where id=config.external_series_id)
      for update nowait;
    if not found then raise exception 'Official series identity unavailable' using errcode='55000'; end if;
    archived_before := coalesce(old.platform_settings->>'p05_archived','false')='true';
    archived_after := coalesce(new.platform_settings->>'p05_archived','false')='true';

    if new.status is distinct from old.status or new.registration_open is distinct from old.registration_open
       or archived_after is distinct from archived_before then
      if auth.uid() is null or not private.has_role(array['owner']) then
        raise exception 'Owner required for official lifecycle' using errcode='42501';
      end if;
    end if;
    if archived_before and not archived_after then
      raise exception 'Official archive cannot be reversed' using errcode='55000';
    end if;
    if series_status is distinct from (case old.status
      when 'draft' then 'planned' when 'published' then 'planned'
      when 'ongoing' then 'started' when 'completed' then case when archived_before then 'archived' else 'completed' end
      when 'cancelled' then 'cancelled' end) then
      raise exception 'Official series and tournament lifecycle disagree' using errcode='55000';
    end if;

    if new.status is distinct from old.status then
      if old.status='draft' and new.status='published' then
        null;
      elsif old.status in ('draft','published') and new.status='cancelled' then
        if new.registration_open then raise exception 'Close registration before cancellation' using errcode='55000'; end if;
        update private.p02_external_series set lifecycle_status='cancelled' where id=config.external_series_id;
      elsif old.status='published' and new.status='ongoing' then
        if old.registration_open or new.registration_open or config.roster_locked_at is null
          or exists(select from public.registrations where tournament_id=old.id and status='pending' and not is_reserve)
          or (select count(*) from public.registrations where tournament_id=old.id and status in ('approved','registered') and not is_reserve)<2
        then raise exception 'Closed and locked official roster required' using errcode='55000'; end if;
        if config.rules->>'format'='groups_knockout' then
          if not exists(select from private.p03_group_stage where tournament_id=old.id)
             or not exists(select from public.matches where tournament_id=old.id and p03_group_id is not null)
          then raise exception 'Official group schedule required' using errcode='55000'; end if;
        else
          select draw into bracket from public.tournament_knockout_draws where tournament_id=old.id;
          if bracket->>'p04_revision' is null or jsonb_typeof(bracket->'matches') is distinct from 'array' then
            raise exception 'Official knockout draw required' using errcode='55000'; end if;
          if jsonb_array_length(bracket->'matches')=0 then
            raise exception 'Official knockout draw required' using errcode='55000'; end if;
        end if;
        -- Recheck every accepted participant at explicit start; a suspension
        -- issued after roster lock must not silently become an eligible start.
        perform private.p02_validate_members(old.id,r.id) from public.registrations r
          where r.tournament_id=old.id and r.status in ('approved','registered') and not r.is_reserve
          order by r.plato_id collate pg_catalog."C",r.id;
        update private.p02_external_series set lifecycle_status='started' where id=config.external_series_id;
      elsif old.status='ongoing' and new.status='completed' then
        if new.registration_open then raise exception 'Registration must be closed' using errcode='55000'; end if;
        select draw into bracket from public.tournament_knockout_draws where tournament_id=old.id;
        if bracket->>'p04_revision' is null or jsonb_typeof(bracket->'matches') is distinct from 'array' then
          raise exception 'Official final results required' using errcode='55000'; end if;
        if jsonb_array_length(bracket->'matches')=0 or exists(
          select from jsonb_array_elements(bracket->'matches') m where nullif(m->>'winner_registration_id','') is null
        ) then raise exception 'Official final results required' using errcode='55000'; end if;
        if config.rules->>'format'='groups_knockout' and not exists(
          select from private.p03_group_stage where tournament_id=old.id and finalized
        ) then raise exception 'Official group results required' using errcode='55000'; end if;
        update private.p02_external_series set lifecycle_status='completed' where id=config.external_series_id;
      else
        raise exception 'Invalid official lifecycle transition' using errcode='55000';
      end if;
    end if;
    if new.registration_open and new.status<>'published' then
      raise exception 'Official registration can only open before start' using errcode='55000';
    end if;
    if archived_after and not archived_before then
      if old.status<>'completed' or new.status<>'completed' or series_status<>'completed' then
        raise exception 'Complete the official series before archive' using errcode='55000';
      end if;
      update private.p02_external_series set lifecycle_status='archived' where id=config.external_series_id;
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
$function$;
CREATE OR REPLACE FUNCTION private.p02_registration_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$;
commit;
