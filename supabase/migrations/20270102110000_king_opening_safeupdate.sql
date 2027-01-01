begin;
-- R09: production PostgREST authenticator loads safeupdate; scope singleton writes explicitly.
create or replace function public.rewards_king_opening_config(p_day date,p_capacity integer,p_rules text,p_open boolean) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); o rewards.king_opening%rowtype;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening for update;
 if o.status in ('playing','complete') or exists(select 1 from rewards.king_reigns) then raise exception 'king_opening_locked'; end if;
 if p_day is null or p_day<=rewards.ac_day() or p_capacity is null or p_capacity not between 2 and 32 or p_open is null or nullif(btrim(p_rules),'') is null or length(p_rules)>2000 then raise exception 'king_opening_invalid'; end if;
 if p_capacity<(select count(*) from rewards.king_opening_entries where cancelled_at is null) then raise exception 'king_existing_capacity'; end if;
 update rewards.king_opening set match_day=p_day,capacity=p_capacity,status=case when p_open then 'open' else 'draft' end where singleton;
 update rewards.king_settings set win_min=5,win_max=7,rules=btrim(p_rules) where singleton;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.opening_config','king_opening','Owner opening configuration',jsonb_build_object('day',p_day,'capacity',p_capacity,'open',p_open));
end$$;

create or replace function public.rewards_king_opening_draw() returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); o rewards.king_opening%rowtype; ids uuid[]; bye_positions int[]; n int; size int:=2; round_count int:=1; j int; k int; pos int:=1; aa uuid; bb uuid;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening;
 if o.status in ('playing','complete') then raise exception 'king_draw_already_done';end if;
 if o.status<>'open' or o.match_day>rewards.ac_day() or not rewards.report_mode_is_active() then raise exception 'king_draw_not_ready';end if;
 if not exists(select 1 from rewards.king_reward_policy where approved_at is not null) then raise exception 'king_reward_policy_required';end if;
 if exists(select 1 from rewards.king_opening_entries e where e.cancelled_at is null and not exists(select 1 from rewards.cm154_members() m where m.member_id=e.player_id)) then raise exception 'king_inactive_player';end if;
 select array_agg(player_id order by gen_random_uuid()) into ids from rewards.king_opening_entries where cancelled_at is null;
 n:=coalesce(cardinality(ids),0);
 if n<2 or n>o.capacity then raise exception 'king_opening_count';end if;
 while size<n loop size:=size*2;round_count:=round_count+1;end loop;
 select coalesce(array_agg(x),array[]::int[]) into bye_positions from (select i as x from generate_series(1,size/2) i order by gen_random_uuid() limit size-n) z;
 update rewards.king_opening set status='playing',rounds=round_count,drawn_at=clock_timestamp(),drawn_by=actor where singleton;
 for j in 1..round_count loop
  insert into rewards.king_opening_matches(round_no,position) select j,i from generate_series(1,size/(2^j)::integer) i;
 end loop;
 for k in 1..(size/2) loop
  aa:=ids[pos];pos:=pos+1;bb:=null;
  if not (k=any(bye_positions)) then bb:=ids[pos];pos:=pos+1;end if;
  update rewards.king_opening_matches set a=aa,b=bb,state=case when bb is null then 'bye' else 'ready' end,winner=case when bb is null then aa end where round_no=1 and position=k;
  if bb is null then perform rewards.king_opening_advance(1,k,aa);end if;
 end loop;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.opening_draw','king_opening','Immutable randomized knockout draw',jsonb_build_object('count',n,'size',size,'seed_order',ids,'bye_positions',bye_positions));
end$$;

create or replace function public.rewards_king_opening_result(p_match uuid,p_a integer,p_b integer,p_revision integer,p_reason text default null) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); o rewards.king_opening%rowtype; m rewards.king_opening_matches%rowtype; w uuid; e rewards.king_opening_entries%rowtype; old_w uuid;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening;
 if o.status<>'playing' or o.match_day>rewards.ac_day() or not rewards.report_mode_is_active() then raise exception 'king_opening_closed';end if;
 select * into strict m from rewards.king_opening_matches where id=p_match for update;
 if m.revision is distinct from p_revision or m.state not in ('ready','played') then raise exception 'king_stale_match';end if;
 if p_a is null or p_b is null or not ((p_a between 5 and 7 and p_b between 0 and 4) or (p_b between 5 and 7 and p_a between 0 and 4)) then raise exception 'king_invalid_score';end if;
 if m.state='played' and (nullif(btrim(p_reason),'') is null or length(p_reason)>500) then raise exception 'king_reason_required';end if;
 if m.round_no<o.rounds and exists(select 1 from rewards.king_opening_matches where round_no=m.round_no+1 and position=(m.position+1)/2 and state not in ('waiting','ready')) then raise exception 'king_opening_parent_locked';end if;
 w:=case when p_a>p_b then m.a else m.b end;old_w:=m.winner;
 if not exists(select 1 from rewards.cm154_members() where member_id=w) then raise exception 'king_inactive_player';end if;
 update rewards.king_opening_matches set score_a=p_a,score_b=p_b,winner=w,state='played',revision=revision+1,resolved_at=clock_timestamp(),resolved_by=actor where id=m.id;
 if m.round_no=o.rounds then
  if exists(select 1 from rewards.king_reigns) then raise exception 'king_already_started';end if;
  select * into strict e from rewards.king_opening_entries where player_id=w;
  insert into rewards.king_reigns(player_id,display_name,plato_id) values(w,e.name,e.plato);
  update rewards.king_opening set status='complete',winner_id=w where singleton;
  update rewards.king_settings set enabled=true where singleton;
 else perform rewards.king_opening_advance(m.round_no,m.position,w);end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.opening_result','king_opening_match',m.id,coalesce(nullif(btrim(p_reason),''),'Confirmed result'),jsonb_build_object('score_a',p_a,'score_b',p_b,'winner',w,'previous_winner',old_w,'previous_score_a',m.score_a,'previous_score_b',m.score_b));
end$$;
CREATE OR REPLACE FUNCTION public.rewards_king_config(p_enabled boolean, p_capacity integer, p_rules text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare actor uuid:=private.cm113_assert_owner();
begin
 perform 1 from rewards.king_settings for update;
 if p_enabled is null or p_capacity is null or p_capacity not between 1 and 20 or p_rules is null or length(btrim(p_rules))>2000 then raise exception 'king_invalid_config'; end if;
 if p_enabled and (not exists(select 1 from rewards.king_reigns where ended_at is null) or btrim(p_rules)='' or (select win_min is null or win_max is null from rewards.king_settings)) then raise exception 'king_initial_and_rules_required'; end if;
 if p_capacity<(select count(*) from rewards.king_requests where day=rewards.ac_day()+1 and state='queued') then raise exception 'king_existing_capacity'; end if;
 update rewards.king_settings set enabled=p_enabled,daily_capacity=p_capacity,rules=btrim(p_rules) where singleton;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.config','king_settings','Owner configuration',jsonb_build_object('enabled',p_enabled,'capacity',p_capacity,'rules',p_rules));
end $function$;

CREATE OR REPLACE FUNCTION public.rewards_king_reward_config(p_capture integer, p_defense integer, p_three integer, p_seven integer, p_fifteen integer, p_thirty integer, p_payments boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare actor uuid:=private.cm113_assert_owner(); cfg rewards.king_reward_policy%rowtype;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict cfg from rewards.king_reward_policy for update;
 if p_payments is null or exists(select 1 from unnest(array[p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty]) x where x is null or x not between 0 and 1000) then raise exception 'king_invalid_rewards'; end if;
 if cfg.approved_at is not null then
  if row(cfg.capture,cfg.defense,cfg.three_defenses,cfg.seven_days,cfg.fifteen_days,cfg.thirty_days) is distinct from row(p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty) then raise exception 'king_reward_policy_locked'; end if;
  update rewards.king_reward_policy set payments_enabled=p_payments where singleton;
 else
  if p_payments and exists(select 1 from rewards.king_reigns) then raise exception 'king_reward_policy_before_start'; end if;
  update rewards.king_reward_policy set capture=p_capture,defense=p_defense,three_defenses=p_three,seven_days=p_seven,fifteen_days=p_fifteen,thirty_days=p_thirty,payments_enabled=p_payments,approved_at=case when p_payments then clock_timestamp() end,approved_by=case when p_payments then actor end where singleton;
 end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.reward_config','king_reward_policy','Owner reward configuration',jsonb_build_object('payments_enabled',p_payments,'amounts',array[p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty]));
end $function$;

notify pgrst,'reload schema';
commit;
