-- CM115-R01 candidate: counts only, scoped to the current authenticated tournament actor.
-- The p08 service's RLS may hide pending/reserve rows from schedule/results-only managers.
-- Apply only via reviewed IR database release; no live writes in this candidate.
begin;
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
commit;
