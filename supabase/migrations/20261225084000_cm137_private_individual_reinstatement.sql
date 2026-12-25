-- CM137: admin-only restoration of an existing previously approved row (no frontend deployment).
-- Existing trigger, grants, normal role checks and all other transitions are preserved.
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

  -- CM137: tightly constrained reinstatement of a previously approved individual row.
  -- No application role gets access to the private maintenance entry point.
  if tg_op = 'UPDATE' and old.status='withdrawn' and new.status='approved'
     and session_user='postgres' and auth.uid() is null
     and current_setting('plato.cm137_reinstate',true)=old.id::text then
    if config.roster_locked_at is not null or t.status <> 'published'
       or t.starts_at is null or t.starts_at <= clock_timestamp()
       or t.registration_open is distinct from false
       or exists(select from private.p03_group_stage where tournament_id=target)
       or exists(select from public.tournament_knockout_draws where tournament_id=target) then
      raise exception 'Reinstatement requires closed signup, unlocked pre-draw roster' using errcode='55000';
    end if;
    perform private.p02_lock_planned_series(target);
    if (to_jsonb(new)-'status') is distinct from (to_jsonb(old)-'status')
       or old.registration_type is distinct from 'individual'
       or old.slot_count is distinct from 1
       or old.is_reserve is distinct from false
       or old.reserve_position is not null
       or old.rules_accepted_at is null
       or config.rules->>'capacity_unit' is distinct from 'players'
       or not exists(select from public.audit_logs a where a.entity_type='registrations'
             and a.entity_id=old.id::text and a.details->>'status_after'='approved')
       or not exists(select from public.profiles p where p.id=old.player_id
             and p.plato_id collate pg_catalog."C"=old.plato_id collate pg_catalog."C")
       or not exists(select from auth.users u where u.id=old.player_id
             and u.email_confirmed_at is not null and u.deleted_at is null
             and (u.banned_until is null or u.banned_until<=clock_timestamp())) then
       raise exception 'Reinstatement requires an unchanged previously approved verified individual' using errcode='42501';
    end if;
    if t.capacity is null or (select coalesce(sum(slot_count),0) from public.registrations
         where tournament_id=target and status in ('pending','approved','registered') and not is_reserve) >= t.capacity
       or exists(select from public.registrations where tournament_id=target
            and is_reserve and status in ('pending','approved','registered')) then
      raise exception 'No vacant main slot or reserve priority applies' using errcode='55000';
    end if;
    if nullif(btrim(current_setting('plato.cm137_reason',true)),'') is null
       or length(current_setting('plato.cm137_reason',true))>300 then
       raise exception 'Reinstatement reason required' using errcode='22023';
    end if;
    perform private.p02_validate_members(target,old.id);
    insert into public.audit_logs(actor_id,action,entity_type,entity_id,details)
      values(null,'owner_approved_maintenance_reinstatement','registrations',old.id::text,
        jsonb_build_object('tournament_id',target,'status_before','withdrawn','status_after','approved',
          'execution_role',session_user::text,'reason',btrim(current_setting('plato.cm137_reason',true))));
    return new;
  end if;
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
  -- Explicit owner-recorded withdrawals preserve the row, member records and audit history.
  if new.status='withdrawn' and old.status in ('pending','approved','registered') then
    if private.cm115_can_remove_registration(target) is distinct from true then
      raise exception 'Removal permission required to record withdrawal' using errcode='42501';
    end if;
    if (to_jsonb(new)-'status') is distinct from (to_jsonb(old)-'status')
       or exists(select from private.p03_group_stage where tournament_id=target) then
      raise exception 'Withdrawal cannot modify registration details or a drawn roster' using errcode='55000';
    end if;
    return new;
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
CREATE OR REPLACE FUNCTION private.cm137_reinstate_individual_registration(p_tournament uuid,p_registration uuid,p_expected_plato_id text,p_reason text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $cm137$
DECLARE changed integer;
BEGIN
  IF session_user <> 'postgres' OR current_user <> 'postgres' OR auth.uid() IS NOT NULL THEN
    RAISE EXCEPTION 'Database maintenance role required' USING ERRCODE='42501';
  END IF;
  IF p_tournament IS NULL OR p_registration IS NULL OR nullif(btrim(p_expected_plato_id),'') IS NULL
     OR nullif(btrim(p_reason),'') IS NULL OR length(btrim(p_reason))>300 THEN
    RAISE EXCEPTION 'Exact identity and approval reference required' USING ERRCODE='22023';
  END IF;
  PERFORM set_config('plato.cm137_reinstate',p_registration::text,true);
  PERFORM set_config('plato.cm137_reason',btrim(p_reason),true);
  UPDATE public.registrations SET status='approved'
    WHERE id=p_registration AND tournament_id=p_tournament AND status='withdrawn'
      AND plato_id COLLATE pg_catalog."C"=p_expected_plato_id COLLATE pg_catalog."C";
  GET DIAGNOSTICS changed=ROW_COUNT;
  IF changed<>1 THEN RAISE EXCEPTION 'Exact withdrawn row not found' USING ERRCODE='55000'; END IF;
  PERFORM set_config('plato.cm137_reinstate','',true);
  PERFORM set_config('plato.cm137_reason','',true);
  RETURN 'approved';
END $cm137$;
REVOKE ALL ON FUNCTION private.cm137_reinstate_individual_registration(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.cm137_reinstate_individual_registration(uuid,uuid,text,text) TO postgres;
