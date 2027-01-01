begin;
alter table rewards.king_settings add column home_visible boolean not null default true;
create function public.rewards_king_home_visibility() returns boolean language plpgsql stable security definer set search_path='pg_catalog' as $$
begin perform private.cm113_assert_owner(); return (select home_visible from rewards.king_settings); end$$;
create function public.rewards_king_set_home_visibility(p_visible boolean) returns boolean language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); changed boolean;
begin
 if p_visible is null then raise exception 'king_invalid_visibility';end if;
 update rewards.king_settings set home_visible=p_visible where singleton and home_visible is distinct from p_visible returning true into changed;
 if coalesce(changed,false) then insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.home_visibility','king_settings','Owner homepage visibility only',jsonb_build_object('visible',p_visible));end if;
 return (select home_visible from rewards.king_settings);
end$$;
revoke all on function public.rewards_king_home_visibility(),public.rewards_king_set_home_visibility(boolean) from public,anon,authenticated,service_role;
grant execute on function public.rewards_king_home_visibility(),public.rewards_king_set_home_visibility(boolean) to authenticated;
create or replace function public.plato_king_public_summary() returns jsonb language sql stable security definer set search_path='pg_catalog' as $$
 select jsonb_build_object('visible',o.status<>'draft' or k.enabled,'status',o.status,'match_day',o.match_day,'opening_capacity',o.capacity,
 'opening_count',(select count(*) from rewards.king_opening_entries where cancelled_at is null),
 'can_join',o.status='open' and o.match_day=rewards.ac_day()+1 and rewards.report_mode_is_active(),
 'enabled',k.enabled and rewards.report_mode_is_active(),'day',rewards.ac_day(),'daily_capacity',k.daily_capacity,
 'tomorrow_count',(select count(*) from rewards.king_requests where day=rewards.ac_day()+1 and state='queued'),
 'king_name',(select r.display_name from rewards.king_reigns r where ended_at is null))
 from rewards.king_opening o cross join rewards.king_settings k where k.home_visible and (o.status<>'draft' or k.enabled)
$$;
commit;
