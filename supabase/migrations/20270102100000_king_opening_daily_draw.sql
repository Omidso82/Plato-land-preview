begin;
-- R08: one opening knockout, immutable random draws, then permanent daily crown.
-- This migration must only be introduced before the first crown or requests exist.
do $$begin
 if exists(select 1 from rewards.king_reigns) or exists(select 1 from rewards.king_requests) or exists(select 1 from rewards.king_reward_payments) then
  raise exception 'king_r08_requires_unstarted_competition';
 end if;
end$$;
update rewards.king_settings set win_min=5,win_max=7 where singleton;
create table rewards.king_opening (
 singleton boolean primary key default true check(singleton),
 match_day date, capacity integer not null default 6 check(capacity between 2 and 32),
 status text not null default 'draft' check(status in ('draft','open','playing','complete')),
 rounds integer check(rounds between 1 and 5), drawn_at timestamptz, drawn_by uuid, winner_id uuid references rewards.players(id),
 check(status='draft' or match_day is not null),
 check((status in ('playing','complete'))=(drawn_at is not null)),
 check((status='complete')=(winner_id is not null))
);
insert into rewards.king_opening default values;
create table rewards.king_opening_entries (
 player_id uuid primary key references rewards.players(id), name text not null, plato text not null,
 registered_at timestamptz not null default clock_timestamp(), cancelled_at timestamptz
);
create table rewards.king_opening_matches (
 id uuid primary key default gen_random_uuid(),
 round_no integer not null check(round_no between 1 and 5), position integer not null check(position>0),
 a uuid references rewards.king_opening_entries(player_id), b uuid references rewards.king_opening_entries(player_id),
 score_a integer check(score_a between 0 and 7), score_b integer check(score_b between 0 and 7),
 winner uuid references rewards.king_opening_entries(player_id),
 state text not null default 'waiting' check(state in ('waiting','ready','bye','played')), revision integer not null default 0,
 resolved_at timestamptz,resolved_by uuid,
 unique(round_no,position), check(a is null or b is null or a<>b),
 check(winner is null or winner=a or winner=b),
 check((state in ('bye','played'))=(winner is not null)),
 check(state<>'ready' or (a is not null and b is not null)),
 check(state<>'played' or (a is not null and b is not null and score_a is not null and score_b is not null and resolved_at is not null and resolved_by is not null))
);
create table rewards.king_daily_draws (day date primary key, drawn_at timestamptz not null default clock_timestamp(), actor uuid not null, count integer not null check(count>0));
alter table rewards.king_opening enable row level security;
alter table rewards.king_opening_entries enable row level security;
alter table rewards.king_opening_matches enable row level security;
alter table rewards.king_daily_draws enable row level security;
revoke all on rewards.king_opening,rewards.king_opening_entries,rewards.king_opening_matches,rewards.king_daily_draws from public,anon,authenticated,service_role;

create function public.rewards_king_opening_state(p_owner boolean default false) returns jsonb
language plpgsql volatile security definer set search_path='pg_catalog' as $$
declare me uuid; o rewards.king_opening%rowtype; d date:=rewards.ac_day();
begin
 if p_owner then perform private.cm113_assert_owner(); else me:=rewards.cm154_require_member(); end if;
 select * into strict o from rewards.king_opening;
 return jsonb_build_object('status',o.status,'match_day',o.match_day,'capacity',o.capacity,'rounds',o.rounds,'drawn_at',o.drawn_at,
 'visible',p_owner or o.status<>'draft' or exists(select 1 from rewards.king_opening_entries where player_id=me and cancelled_at is null),
 'count',(select count(*) from rewards.king_opening_entries where cancelled_at is null),
 'mine',exists(select 1 from rewards.king_opening_entries where player_id=me and cancelled_at is null),
 'can_join',o.status='open' and o.match_day=d+1 and rewards.report_mode_is_active(),
 'entries',case when p_owner or o.status in ('playing','complete') then coalesce((select jsonb_agg(jsonb_build_object('id',player_id,'name',name,'plato',plato,'mine',player_id=me) order by registered_at,plato) from rewards.king_opening_entries where cancelled_at is null),'[]'::jsonb) else '[]'::jsonb end,
 'matches',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'round',m.round_no,'position',m.position,'state',m.state,'revision',m.revision,
 'a',case when a.player_id is not null then jsonb_build_object('id',a.player_id,'name',a.name,'plato',a.plato,'mine',a.player_id=me) end,
 'b',case when b.player_id is not null then jsonb_build_object('id',b.player_id,'name',b.name,'plato',b.plato,'mine',b.player_id=me) end,
 'winner',m.winner,'score_a',m.score_a,'score_b',m.score_b) order by m.round_no,m.position)
 from rewards.king_opening_matches m left join rewards.king_opening_entries a on a.player_id=m.a left join rewards.king_opening_entries b on b.player_id=m.b),'[]'::jsonb),
 'daily',coalesce((select jsonb_agg(x order by x.day) from (select q.day,count(*) filter(where q.state='queued') as pending,count(*) filter(where q.state='played') as played, max(g.drawn_at) as drawn_at from rewards.king_requests q left join rewards.king_daily_draws g on g.day=q.day where q.day between d-7 and d+1 or (p_owner and q.state='queued') group by q.day) x),'[]'::jsonb));
end$$;

create function public.rewards_king_opening_config(p_day date,p_capacity integer,p_rules text,p_open boolean) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); o rewards.king_opening%rowtype;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening for update;
 if o.status in ('playing','complete') or exists(select 1 from rewards.king_reigns) then raise exception 'king_opening_locked'; end if;
 if p_day is null or p_day<=rewards.ac_day() or p_capacity is null or p_capacity not between 2 and 32 or p_open is null or nullif(btrim(p_rules),'') is null or length(p_rules)>2000 then raise exception 'king_opening_invalid'; end if;
 if p_capacity<(select count(*) from rewards.king_opening_entries where cancelled_at is null) then raise exception 'king_existing_capacity'; end if;
 update rewards.king_opening set match_day=p_day,capacity=p_capacity,status=case when p_open then 'open' else 'draft' end;
 update rewards.king_settings set win_min=5,win_max=7,rules=btrim(p_rules);
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.opening_config','king_opening','Owner opening configuration',jsonb_build_object('day',p_day,'capacity',p_capacity,'open',p_open));
end$$;

create function public.rewards_king_opening_join(p_join boolean) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare me uuid:=rewards.cm154_require_member(); o rewards.king_opening%rowtype; m record;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening;
 if p_join is null or o.status<>'open' or o.match_day<>rewards.ac_day()+1 or not rewards.report_mode_is_active() then raise exception 'king_opening_closed'; end if;
 if not p_join then update rewards.king_opening_entries set cancelled_at=clock_timestamp() where player_id=me and cancelled_at is null; return;end if;
 if exists(select 1 from rewards.king_opening_entries where player_id=me and cancelled_at is null) then return;end if;
 if (select count(*) from rewards.king_opening_entries where cancelled_at is null)>=o.capacity then raise exception 'king_full';end if;
 select * into strict m from rewards.cm154_members() where member_id=me;
 insert into rewards.king_opening_entries(player_id,name,plato) values(me,coalesce(nullif(m.display_name,''),m.plato_id),m.plato_id)
 on conflict(player_id) do update set cancelled_at=null,registered_at=clock_timestamp(),name=excluded.name,plato=excluded.plato;
end$$;

create function public.rewards_king_opening_remove(p_player uuid,p_reason text) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner();
begin
 perform 1 from rewards.king_settings for update;
 if (select status from rewards.king_opening) not in ('draft','open') then raise exception 'king_opening_locked';end if;
 if nullif(btrim(p_reason),'') is null or length(p_reason)>500 then raise exception 'king_reason_required';end if;
 update rewards.king_opening_entries set cancelled_at=clock_timestamp() where player_id=p_player and cancelled_at is null;
 if not found then raise exception 'king_opening_invalid';end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) values(actor,'king.opening_remove','king_opening_entry',p_player,btrim(p_reason));
end$$;

-- Internal match advancement: each child owns exactly one parent slot.
create function rewards.king_opening_advance(p_round integer,p_pos integer,p_winner uuid) returns void
language plpgsql set search_path='pg_catalog' as $$
begin
 if p_round>=(select rounds from rewards.king_opening) then return;end if;
 update rewards.king_opening_matches set
 a=case when p_pos%2=1 then p_winner else a end,
 b=case when p_pos%2=0 then p_winner else b end,
 state=case when (case when p_pos%2=1 then p_winner else a end) is not null and (case when p_pos%2=0 then p_winner else b end) is not null then 'ready' else 'waiting' end,
 revision=revision+1
 where round_no=p_round+1 and position=(p_pos+1)/2 and state in ('waiting','ready');
 if not found then raise exception 'king_opening_parent_locked';end if;
end$$;
revoke all on function rewards.king_opening_advance(integer,integer,uuid) from public,anon,authenticated,service_role;

create function public.rewards_king_opening_draw() returns void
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
 update rewards.king_opening set status='playing',rounds=round_count,drawn_at=clock_timestamp(),drawn_by=actor;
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

create function public.rewards_king_opening_result(p_match uuid,p_a integer,p_b integer,p_revision integer,p_reason text default null) returns void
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
  update rewards.king_opening set status='complete',winner_id=w;
  update rewards.king_settings set enabled=true;
 else perform rewards.king_opening_advance(m.round_no,m.position,w);end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.opening_result','king_opening_match',m.id,coalesce(nullif(btrim(p_reason),''),'Confirmed result'),jsonb_build_object('score_a',p_a,'score_b',p_b,'winner',w,'previous_winner',old_w,'previous_score_a',m.score_a,'previous_score_b',m.score_b));
end$$;

create function public.rewards_king_daily_draw(p_day date) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); n int; shift int;
begin
 perform 1 from rewards.king_settings for update;
 if not (select enabled from rewards.king_settings) or not rewards.report_mode_is_active() then raise exception 'king_closed';end if;
 if p_day is null or p_day>rewards.ac_day() then raise exception 'king_draw_not_ready';end if;
 if exists(select 1 from rewards.king_daily_draws where day=p_day) then raise exception 'king_draw_already_done';end if;
 if exists(select 1 from rewards.king_requests q where q.day<p_day and q.state='queued' and not exists(select 1 from rewards.king_daily_draws g where g.day=q.day)) then raise exception 'king_draw_earlier_pending';end if;
 select count(*) into n from rewards.king_requests where day=p_day and state='queued';
 if n=0 then raise exception 'king_draw_not_ready';end if;
 select coalesce(max(position),0)+count(*)+1 into shift from rewards.king_requests where day=p_day;
 update rewards.king_requests set position=position+shift where day=p_day;
 with randomized as (select id,row_number() over(order by case when state='queued' then 0 else 1 end,gen_random_uuid())::integer as new_pos from rewards.king_requests where day=p_day)
 update rewards.king_requests q set position=r.new_pos from randomized r where q.id=r.id;
 insert into rewards.king_daily_draws(day,actor,count) values(p_day,actor,n);
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.daily_draw','king_daily_draw','Immutable random daily order',jsonb_build_object('day',p_day,'order',(select jsonb_agg(jsonb_build_object('id',id,'position',position) order by position) from rewards.king_requests where day=p_day and state='queued')));
end$$;

-- Keep the existing RPC names but prohibit bypassing the opening and require the draw.
create or replace function public.rewards_king_start(p_plato text) returns uuid
language plpgsql security definer set search_path='pg_catalog' as $$
begin perform private.cm113_assert_owner();raise exception 'king_opening_required';end$$;
create or replace function public.rewards_king_score_config(p_min integer,p_max integer) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
begin perform private.cm113_assert_owner();if p_min is distinct from 5 or p_max is distinct from 7 then raise exception 'king_invalid_score';end if;end$$;

create or replace function public.rewards_king_resolve(p_request uuid,p_expected_reign uuid,p_action text,p_score text,p_reason text) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); cfg rewards.king_settings%rowtype; q rewards.king_requests%rowtype; k rewards.king_reigns%rowtype; winner uuid; at_time timestamptz; pts text[]; a integer; b integer;
begin
 select * into strict cfg from rewards.king_settings for update;
 if not cfg.enabled or not rewards.report_mode_is_active() then raise exception 'king_closed'; end if;
 select * into strict k from rewards.king_reigns where ended_at is null;
 if k.id is distinct from p_expected_reign then raise exception 'king_stale_crown'; end if;
 select * into q from rewards.king_requests where state='queued' and day<=rewards.ac_day() order by day,position limit 1 for update;
 if not found or q.id is distinct from p_request then raise exception 'king_not_next'; end if;
 if not exists(select 1 from rewards.king_daily_draws where day=q.day) then raise exception 'king_draw_required';end if;
 if p_action is null or p_action not in ('defender','challenger','void') then raise exception 'king_invalid_result'; end if;
 if p_action='void' then
 if nullif(btrim(p_reason),'') is null or length(p_reason)>500 then raise exception 'king_reason_required'; end if;
 update rewards.king_requests set state='void',defender_reign=k.id,reason=btrim(p_reason),resolved_at=clock_timestamp(),resolved_by=actor where id=q.id;
 else
 if p_score is null or p_score !~ '^[0-7]-[0-7]$' or cfg.win_min is null or cfg.win_max is null then raise exception 'king_score_required'; end if;
 pts:=string_to_array(p_score,'-'); a:=pts[1]::integer; b:=pts[2]::integer;
 if (p_action='defender' and not (a between cfg.win_min and cfg.win_max and b<cfg.win_min)) or (p_action='challenger' and not (b between cfg.win_min and cfg.win_max and a<cfg.win_min)) then raise exception 'king_invalid_score'; end if;
 if q.challenger_id=k.player_id then raise exception 'king_self_match'; end if;
 if not exists(select 1 from rewards.cm154_members() where member_id=q.challenger_id) or not exists(select 1 from rewards.cm154_members() where member_id=k.player_id) then raise exception 'king_inactive_player'; end if;
 winner:=case when p_action='defender' then k.player_id else q.challenger_id end; at_time:=clock_timestamp();
 update rewards.king_requests set state='played',defender_reign=k.id,winner_id=winner,score=btrim(p_score),resolved_at=at_time,resolved_by=actor where id=q.id;
 if winner=q.challenger_id then
 update rewards.king_reigns set ended_at=at_time where id=k.id;
 insert into rewards.king_reigns(player_id,display_name,plato_id,started_at) values(winner,q.challenger_name,q.challenger_plato,at_time);
 -- A new champion may already have registered for tomorrow; no self-play.
 update rewards.king_requests set state='void',reason='New crown holder; no self-match',resolved_at=at_time,resolved_by=actor where challenger_id=winner and state='queued';
 end if;
 end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.resolve','king_request',q.id,case when p_action='void' then btrim(p_reason) else 'Confirmed result' end,jsonb_build_object('action',p_action,'score',p_score,'defender_reign',k.id,'winner',winner));
end $$;
create or replace function public.rewards_king_state(p_owner boolean default false) returns jsonb
language plpgsql volatile security definer set search_path='pg_catalog' as $$
declare me uuid; d date:=rewards.ac_day(); cfg rewards.king_settings%rowtype;
begin
 if p_owner then perform private.cm113_assert_owner(); else me:=rewards.cm154_require_member(); end if;
 select * into strict cfg from rewards.king_settings;
 return jsonb_build_object('enabled',cfg.enabled,'capacity',cfg.daily_capacity,'rules',cfg.rules,'win_min',cfg.win_min,'win_max',cfg.win_max,'day',d,
 'king',(select jsonb_build_object('id',r.id,'name',coalesce(m.display_name,r.display_name),'plato',coalesce(m.plato_id,r.plato_id),'started',r.started_at,'mine',r.player_id=me,
 'defenses',(select count(*) from rewards.king_requests q where q.defender_reign=r.id and q.state='played' and q.winner_id=r.player_id)) from rewards.king_reigns r left join lateral (select x.display_name,x.plato_id from rewards.cm154_members() x where x.member_id=r.player_id limit 1) m on true where ended_at is null),
 'tomorrow_count',(select count(*) from rewards.king_requests where day=d+1 and state='queued'),
 'my_request',(select jsonb_build_object('id',id,'state',state,'position',case when exists(select 1 from rewards.king_daily_draws g where g.day=d+1) then position end) from rewards.king_requests where day=d+1 and challenger_id=me),
 'next',(select jsonb_build_object('id',q.id,'day',q.day,'position',q.position,'name',q.challenger_name,'plato',q.challenger_plato) from rewards.king_requests q where q.state='queued' and q.day<=d and q.day=(select min(day) from rewards.king_requests where state='queued' and day<=d) and exists(select 1 from rewards.king_daily_draws g where g.day=q.day) order by q.day,q.position limit 1),
 'queue',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'day',q.day,'position',case when exists(select 1 from rewards.king_daily_draws g where g.day=q.day) then q.position end,'name',q.challenger_name,'plato',q.challenger_plato,'state',q.state,'mine',q.challenger_id=me,'score',q.score,'winner',case when q.winner_id=q.challenger_id then q.challenger_name else r.display_name end,'defender',r.display_name) order by q.day,q.position) from (select * from rewards.king_requests where (day between d-7 and d+1 or (p_owner and state='queued')) and (p_owner or exists(select 1 from rewards.king_daily_draws g where g.day=king_requests.day)) order by day desc,position limit 400) q left join rewards.king_reigns r on r.id=q.defender_reign),'[]'::jsonb),
 'history',coalesce((select jsonb_agg(jsonb_build_object('name',r.display_name,'plato',r.plato_id,'started',r.started_at,'ended',r.ended_at) order by r.started_at desc) from (select * from rewards.king_reigns order by started_at desc limit 50) r),'[]'::jsonb),
 'ranking',coalesce((select jsonb_agg(z order by z.seconds30 desc,z.plato) from (
 select (array_agg(r.display_name order by r.started_at desc))[1] as name,(array_agg(r.plato_id order by r.started_at desc))[1] as plato,
 floor(sum(greatest(0,extract(epoch from least(coalesce(r.ended_at,now()),now())-greatest(r.started_at,now()-interval '7 days')))))::bigint as seconds7,
 floor(sum(greatest(0,extract(epoch from least(coalesce(r.ended_at,now()),now())-greatest(r.started_at,now()-interval '30 days')))))::bigint as seconds30,
 floor(max(extract(epoch from coalesce(r.ended_at,now())-r.started_at)))::bigint as best
 from rewards.king_reigns r group by r.player_id order by seconds30 desc,plato limit 50) z),'[]'::jsonb));
end $$;
revoke all on function public.rewards_king_opening_state(boolean),public.rewards_king_opening_config(date,integer,text,boolean),public.rewards_king_opening_join(boolean),public.rewards_king_opening_remove(uuid,text),public.rewards_king_opening_draw(),public.rewards_king_opening_result(uuid,integer,integer,integer,text),public.rewards_king_daily_draw(date) from public,anon,authenticated,service_role;
grant execute on function public.rewards_king_opening_state(boolean),public.rewards_king_opening_config(date,integer,text,boolean),public.rewards_king_opening_join(boolean),public.rewards_king_opening_remove(uuid,text),public.rewards_king_opening_draw(),public.rewards_king_opening_result(uuid,integer,integer,integer,text),public.rewards_king_daily_draw(date) to authenticated;
notify pgrst,'reload schema';
commit;
