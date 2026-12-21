-- CM115 owner-only read projection, using existing CM113 owner assertion.
begin;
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
