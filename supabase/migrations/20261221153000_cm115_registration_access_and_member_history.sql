-- CM115: atomic application of three reviewed candidate components in dependency order.
-- Source components remain in ops/ for isolated verification; apply only this migration once.
begin;
-- CM115 candidate, reviewed against actual IR Production functions on 2026-12-21.
-- Existing four section permissions and legacy default access remain unchanged.

alter table public.tournament_manager_section_permissions drop constraint tournament_manager_section_permissions_permission_key_check;
alter table public.tournament_manager_section_permissions add constraint tournament_manager_section_permissions_permission_key_check check(permission_key=any(array['registrations','groups','schedule','results','registration_remove']::text[]));

create or replace function private.cm115_can_remove_registration(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path='' as $fn$
  select auth.uid() is not null and p_tournament_id is not null and
    (private.has_role(array['owner']::text[]) or
     (private.can_manage_tournament_section(p_tournament_id,'registrations') and exists(
       select 1 from public.tournament_manager_access a
       join public.tournament_manager_section_permissions p
         on p.tournament_id=a.tournament_id and p.user_id=a.user_id
       where a.tournament_id=p_tournament_id and a.user_id=auth.uid() and a.permissions_configured
       and p.permission_key='registration_remove')));
$fn$;
revoke all on function private.cm115_can_remove_registration(uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.cm115_can_remove_registration(uuid) to authenticated,p08_ir_service;

-- Delegated legacy removals are limited to a not-yet-started, undrawn published tournament.
-- Owner's existing legacy rights remain intact. Managed rows still use P02 history-preserving withdrawal.
create or replace function private.cm115_legacy_removal_allowed(p_tournament_id uuid)
returns boolean language sql stable security definer set search_path='' as $fn$
 select private.cm115_can_remove_registration(p_tournament_id) and
  (private.has_role(array['owner']::text[]) or (
    not exists(select 1 from private.p02_registration_config c where c.tournament_id=p_tournament_id)
    and exists(select 1 from public.tournaments t where t.id=p_tournament_id and t.status='published' and (t.starts_at is null or t.starts_at>clock_timestamp()))
    and not exists(select 1 from public.tournament_knockout_draws d where d.tournament_id=p_tournament_id)
    and not exists(select 1 from private.p03_group_stage g where g.tournament_id=p_tournament_id)
  ));
$fn$;
revoke all on function private.cm115_legacy_removal_allowed(uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.cm115_legacy_removal_allowed(uuid) to authenticated,p08_ir_service;

CREATE OR REPLACE FUNCTION public.save_tournament_manager_access(p_tournament_id uuid, p_assignments jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_assignment jsonb;
  v_user_id_to_assign uuid;
  v_permissions jsonb;
begin
  if v_user_id is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Only the site owner can manage tournament managers' using errcode='42501';
  end if;
  if p_tournament_id is null then
    raise exception 'Tournament is required' using errcode='22023';
  end if;
  if jsonb_typeof(coalesce(p_assignments,'null'::jsonb)) <> 'array' then
    raise exception 'Assignments must be a JSON array' using errcode='22023';
  end if;
  if jsonb_array_length(p_assignments) > 2 then
    raise exception 'At most two managers may be assigned to one tournament' using errcode='22023';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_assignments) a
    where jsonb_typeof(a->'permissions') is distinct from 'array'
       or exists (
         select 1
         from jsonb_array_elements_text(coalesce(a->'permissions','[]'::jsonb)) p(value)
         where p.value <> all(array['registrations','groups','schedule','results','registration_remove']::text[])
       )
  ) then
    raise exception 'One or more section permissions are invalid' using errcode='22023';
  end if;

  if exists(select 1 from jsonb_array_elements(p_assignments) a where (a->'permissions') ? 'registration_remove' and not ((a->'permissions') ? 'registrations')) then
    raise exception 'Removal requires registration access' using errcode='22023';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_assignments) a
    group by a->>'user_id'
    having count(*) > 1
  ) then
    raise exception 'Duplicate manager assignment' using errcode='23505';
  end if;

  delete from public.tournament_manager_section_permissions
  where tournament_id=p_tournament_id;

  delete from public.tournament_manager_access a
  where a.tournament_id=p_tournament_id
    and not exists (
      select 1 from jsonb_array_elements(p_assignments) j
      where (j->>'user_id')::uuid=a.user_id
    );

  for v_assignment in select value from jsonb_array_elements(p_assignments) loop
    v_user_id_to_assign := (v_assignment->>'user_id')::uuid;
    v_permissions := coalesce(v_assignment->'permissions','[]'::jsonb);

    insert into public.tournament_manager_access(tournament_id,user_id,granted_by,permissions_configured)
    values(p_tournament_id,v_user_id_to_assign,v_user_id,true)
    on conflict (tournament_id,user_id)
    do update set granted_by=excluded.granted_by, permissions_configured=true;

    insert into public.tournament_manager_section_permissions(tournament_id,user_id,permission_key,granted_by)
    select p_tournament_id,v_user_id_to_assign,p.value,v_user_id
    from jsonb_array_elements_text(v_permissions) p(value);
  end loop;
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

CREATE OR REPLACE FUNCTION private.p02_record_withdrawal(p_tournament_id uuid, p_registration_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if private.cm115_can_remove_registration(p_tournament_id) is distinct from true then
    raise exception 'Removal permission required' using errcode='42501';
  end if;
  perform 1 from public.tournaments where id=p_tournament_id for update;
  if not found or not exists(select from private.p02_registration_config where tournament_id=p_tournament_id) then
    raise exception 'Managed tournament required' using errcode='55000';
  end if;
  perform 1 from public.registrations where id=p_registration_id and tournament_id=p_tournament_id
    and status in ('pending','approved','registered') for update nowait;
  if not found then raise exception 'Active registration required' using errcode='55000'; end if;
  update public.registrations set status='withdrawn' where id=p_registration_id and tournament_id=p_tournament_id;
end $function$;

CREATE OR REPLACE FUNCTION private.p02_fill_capacity_reserves(p_tournament_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare t public.tournaments%rowtype; c private.p02_registration_config%rowtype; next_id uuid;
begin
  if private.cm115_can_remove_registration(p_tournament_id) is distinct from true then
    raise exception 'Removal permission required' using errcode='42501';
  end if;
  select * into t from public.tournaments where id=p_tournament_id for update;
  select * into c from private.p02_registration_config where tournament_id=p_tournament_id;
  if not found or t.status<>'published' or c.roster_locked_at is not null
      or t.starts_at<=clock_timestamp()
      or exists(select from public.tournament_knockout_draws where tournament_id=p_tournament_id)
      or exists(select from private.p03_group_stage where tournament_id=p_tournament_id)
      or t.capacity is null then return; end if;
  loop
    exit when (select coalesce(sum(slot_count),0) from public.registrations
       where tournament_id=t.id and status in ('pending','approved','registered') and not is_reserve)>=t.capacity;
    select r.id into next_id from public.registrations r where r.tournament_id=t.id
      and r.is_reserve and r.status='pending'
      and private.p02_internal_eligible(coalesce(c.series_id,c.external_series_id),r.plato_id)
      and not exists(select from public.registration_members m where m.registration_id=r.id
        and not private.p02_internal_eligible(coalesce(c.series_id,c.external_series_id),m.plato_id))
      order by r.reserve_position nulls last,r.created_at,r.id limit 1 for update of r nowait;
    exit when not found;
    -- The existing registration guard revalidates member identity, suspension, queue and capacity.
    update public.registrations set is_reserve=false,reserve_position=null where id=next_id;
    if not found then raise exception 'Reserve promotion changed concurrently' using errcode='55000'; end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.remove_tournament_registration(p_registration_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_tournament_id uuid;
  v_was_reserve boolean;
  v_status text;
  v_storage_path text;
  v_next_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select r.tournament_id, r.is_reserve, r.status
    into v_tournament_id, v_was_reserve, v_status
  from public.registrations r
  where r.id = p_registration_id
  for update;

  if v_tournament_id is null then
    raise exception 'Registration not found' using errcode = 'P0002';
  end if;

  if not private.cm115_legacy_removal_allowed(v_tournament_id) then
    raise exception 'Not authorized to remove registrations from this tournament' using errcode = '42501';
  end if;

  select e.storage_path into v_storage_path
  from public.registration_evidence e
  where e.registration_id = p_registration_id
  limit 1;

  if not v_was_reserve and v_status in ('pending', 'approved', 'registered') then
    select r.id into v_next_id
    from public.registrations r
    where r.tournament_id = v_tournament_id
      and r.is_reserve = true
      and r.status = 'pending'
      and r.id <> p_registration_id
    order by r.reserve_position nulls last, r.created_at, r.id
    limit 1
    for update;

    if v_next_id is not null then
      update public.registrations
      set is_reserve = false, reserve_position = null
      where id = v_next_id;
    end if;
  end if;

  delete from public.registrations where id = p_registration_id;
  return v_storage_path;
end;
$function$;

-- Maintain exact existing production execution boundaries.
revoke all on function private.p02_registration_guard() from public,anon,authenticated,service_role,p08_ir_service;
revoke all on function private.p02_fill_capacity_reserves(uuid) from public,anon,authenticated,service_role,p08_ir_service;
revoke all on function private.p02_record_withdrawal(uuid,uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.p02_record_withdrawal(uuid,uuid) to p08_ir_service;
revoke all on function public.remove_tournament_registration(uuid) from public,anon,authenticated,service_role;
grant execute on function public.remove_tournament_registration(uuid) to authenticated,service_role;
revoke all on function public.save_tournament_manager_access(uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.save_tournament_manager_access(uuid,jsonb) to authenticated,service_role;

-- Preserve legitimate own pending deletion; assigned managers need the independent removal grant.
alter policy registrations_delete on public.registrations using (
  (player_id=(select auth.uid()) and status='pending')
  or private.cm115_legacy_removal_allowed(tournament_id)
);
-- The old registration-only DELETE policy otherwise permits deletion of private evidence.
alter policy registration_evidence_delete_owner_or_admin on storage.objects using (
  bucket_id='registration-evidence' and (
    exists(select 1 from public.registration_evidence e join public.registrations r on r.id=e.registration_id
      where e.storage_path=objects.name and (e.submitted_by=(select auth.uid()) or private.cm115_legacy_removal_allowed(r.tournament_id)))
    or (case when split_part(name,'/',2) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
         then private.cm115_legacy_removal_allowed(split_part(name,'/',2)::uuid) else false end)
  )
);
-- Prevent a legacy direct UPDATE of an already accepted row from bypassing the separate permission.
create or replace function private.cm115_guard_legacy_removal() returns trigger
language plpgsql security definer set search_path='' as $fn$
begin
  if auth.uid() is not null and not private.has_role(array['owner']::text[])
    and not exists(select 1 from private.p02_registration_config c where c.tournament_id=old.tournament_id)
    and (case when tg_op='DELETE' then not(old.player_id=auth.uid() and old.status='pending')
      else (old.status in ('pending','approved','registered') and new.status='withdrawn')
        or (old.status in ('approved','registered') and new.status='rejected') end) then
    perform 1 from public.tournaments where id=old.tournament_id for update nowait;
    if private.cm115_legacy_removal_allowed(old.tournament_id) is distinct from true then
      raise exception 'Removal permission required' using errcode='42501';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $fn$;
revoke all on function private.cm115_guard_legacy_removal() from public,anon,authenticated,service_role,p08_ir_service;
create trigger cm115_guard_legacy_removal before delete or update of status on public.registrations for each row execute function private.cm115_guard_legacy_removal();

-- CM115-R01 candidate: counts only, scoped to the current authenticated tournament actor.
-- The p08 service's RLS may hide pending/reserve rows from schedule/results-only managers.
-- Apply only via reviewed IR database release; no live writes in this candidate.

create or replace function private.cm115_registration_stats(p_tournament_id uuid)
returns table(capacity integer, occupied integer, reserves integer, "canEdit" boolean, "canWithdraw" boolean)
language plpgsql stable security definer set search_path='' as $fn$
declare v_owner boolean := private.has_role(array['owner']::text[]);
begin
  if auth.uid() is null or not exists(select 1 from unnest(array['registrations','groups','schedule','results']::text[]) as s(permission_key)
      where private.can_manage_tournament_section(p_tournament_id,s.permission_key)) then
    raise exception 'Tournament management permission required' using errcode='42501';
  end if;
  return query select t.capacity::integer,
    (select coalesce(sum(r.slot_count),0)::integer from public.registrations r where r.tournament_id=t.id and r.status in ('pending','approved','registered') and not r.is_reserve),
    (select count(*)::integer from public.registrations r where r.tournament_id=t.id and r.status='pending' and r.is_reserve),
    (v_owner and c.tournament_id is not null and c.roster_locked_at is null and (t.status='draft' or (t.status='published' and t.registration_open))
      and (t.registration_ends_at is null or t.registration_ends_at>clock_timestamp())
      and (t.starts_at is null or t.starts_at>clock_timestamp())
      and not exists(select 1 from public.tournament_knockout_draws d where d.tournament_id=t.id)
      and not exists(select 1 from private.p03_group_stage g where g.tournament_id=t.id)),
    (private.cm115_can_remove_registration(t.id) and c.tournament_id is not null and c.roster_locked_at is null and t.status='published'
      and (t.starts_at is null or t.starts_at>clock_timestamp())
      and not exists(select 1 from public.tournament_knockout_draws d where d.tournament_id=t.id)
      and not exists(select 1 from private.p03_group_stage g where g.tournament_id=t.id))
  from public.tournaments t left join private.p02_registration_config c on c.tournament_id=t.id where t.id=p_tournament_id;
end $fn$;
revoke all on function private.cm115_registration_stats(uuid) from public,anon,authenticated,service_role,p08_ir_service;
grant execute on function private.cm115_registration_stats(uuid) to p08_ir_service,authenticated;
create or replace function public.cm115_registration_counts(p_tournament_id uuid)
returns table(capacity integer,occupied integer,reserves integer) language sql security invoker set search_path='' as $fn$
 select s.capacity,s.occupied,s.reserves from private.cm115_registration_stats(p_tournament_id) s
$fn$;
revoke all on function public.cm115_registration_counts(uuid) from public,anon,authenticated,service_role;
grant execute on function public.cm115_registration_counts(uuid) to authenticated;

-- CM115 owner-only read projection, using existing CM113 owner assertion.

create or replace function private.cm115_owner_member_history(p_player uuid,p_limit integer default 6,p_offset integer default 0)
returns table(transaction_id uuid, earned bigint, available_change bigint, reserved_change bigint, spent_change bigint, created_at timestamptz, reason_key text, source_key text, event_title text, event_note text, event_date date)
language plpgsql security definer set search_path='pg_catalog' as $fn$
declare actor uuid:=private.cm113_assert_owner();
begin
  perform rewards.require_manager_permission(actor,'identity.verify');
  if p_player is null or p_limit is null or p_limit not between 1 and 6 or p_offset is null or p_offset not between 0 and 10000 then
    raise exception 'Invalid member or pagination' using errcode='22023';
  end if;
  return query
  select t.id,t.delta_earned,t.delta_available,t.delta_reserved,t.delta_spent,t.created_at,
    case when e.event_type in ('daily_activity','profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal','challenge_award','manual_credit','manual_debit','correction') then e.event_type
         when t.operation_key like 'reward:reserve:%' then 'reward_reservation'
         when t.operation_key like 'reward:release:%' then 'reward_release'
         when t.operation_key like 'reward:deliver:%' then 'reward_delivery'
         else 'other_transaction' end,
    case when e.event_type='daily_activity' and e.source_ref like 'scanner:%' then 'scanner'
         when e.event_type='daily_activity' and e.source_ref ~ '^[0-9a-fA-F-]{36}$' then 'telegram'
         when e.event_type in ('challenge_award','manual_credit','manual_debit') then 'owner'
         when e.event_type in ('tournament_registration','tournament_no_show','tournament_withdrawal') or (e.event_type='correction' and e.source_ref like 'official:%') then 'tournament'
         when e.event_type='profile_photo' then 'profile'
         else null::text end,d.public_title,d.public_note,e.activity_date
  from rewards.point_transactions t
  left join rewards.activity_events e on e.id=t.event_id and e.player_id=t.player_id
  left join rewards.cm113_event_details d on d.event_id=e.id and d.player_id=e.player_id
  where t.player_id=p_player
  order by t.created_at desc,t.id desc limit p_limit offset p_offset;
end $fn$;
revoke all on function private.cm115_owner_member_history(uuid,integer,integer) from public,anon,authenticated,service_role;
grant execute on function private.cm115_owner_member_history(uuid,integer,integer) to authenticated;
create or replace function public.rewards_cm115_owner_member_history(p_player uuid,p_limit integer default 6,p_offset integer default 0)
returns table(transaction_id uuid, earned bigint, available_change bigint, reserved_change bigint, spent_change bigint, created_at timestamptz, reason_key text, source_key text, event_title text, event_note text, event_date date)
language sql security invoker set search_path='pg_catalog' as $fn$
  select * from private.cm115_owner_member_history(p_player,p_limit,p_offset)
$fn$;
revoke all on function public.rewards_cm115_owner_member_history(uuid,integer,integer) from public,anon,authenticated,service_role;
grant execute on function public.rewards_cm115_owner_member_history(uuid,integer,integer) to authenticated;
commit;
