-- CM30 candidate only; apply after P02-P05, CM27/28 and CORE access.
-- No live migration or additional grant.
begin;
create or replace function private.p02_tournament_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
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
$$;
commit;
