begin;
-- Independent permanent Backgammon crown. Disabled until explicit owner activation.
create table rewards.king_settings (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 daily_capacity integer not null default 5 check(daily_capacity between 1 and 20),
 rules text not null default '' check(length(rules)<=2000),
 win_min integer, win_max integer,
 check((win_min is null and win_max is null) or (win_min between 1 and 7 and win_max between win_min and 7))
);
insert into rewards.king_settings default values;
create table rewards.king_reigns (
 id uuid primary key default gen_random_uuid(),
 player_id uuid not null references rewards.players(id),
 display_name text not null, plato_id text not null,
 started_at timestamptz not null default clock_timestamp(), ended_at timestamptz,
 check(ended_at is null or ended_at>=started_at)
);
create unique index king_one_crown on rewards.king_reigns((true)) where ended_at is null;
create table rewards.king_requests (
 id uuid primary key default gen_random_uuid(),
 day date not null, position integer not null check(position>0),
 challenger_id uuid not null references rewards.players(id),
 challenger_name text not null, challenger_plato text not null,
 state text not null default 'queued' check(state in ('queued','cancelled','played','void')),
 defender_reign uuid references rewards.king_reigns(id), winner_id uuid references rewards.players(id),
 score text, reason text, resolved_at timestamptz, resolved_by uuid,
 created_at timestamptz not null default clock_timestamp(),
 unique(day,challenger_id), unique(day,position),
 check((state='played')=(winner_id is not null)),
 check(state<>'played' or (defender_reign is not null and score is not null and resolved_at is not null and resolved_by is not null))
);
create index king_queue_pending on rewards.king_requests(day,position) where state='queued';
create index king_defense_history on rewards.king_requests(defender_reign,winner_id,resolved_at) where state='played';
alter table rewards.king_settings enable row level security;
alter table rewards.king_reigns enable row level security;
alter table rewards.king_requests enable row level security;
revoke all on rewards.king_settings,rewards.king_reigns,rewards.king_requests from public,anon,authenticated;
create function public.rewards_king_state(p_owner boolean default false) returns jsonb
language plpgsql stable security definer set search_path='pg_catalog' as $$
declare me uuid; d date:=rewards.ac_day(); cfg rewards.king_settings%rowtype;
begin
 if p_owner then perform private.cm113_assert_owner(); else me:=rewards.cm154_require_member(); end if;
 select * into strict cfg from rewards.king_settings;
 return jsonb_build_object('enabled',cfg.enabled,'capacity',cfg.daily_capacity,'rules',cfg.rules,'win_min',cfg.win_min,'win_max',cfg.win_max,'day',d,
 'king',(select jsonb_build_object('id',r.id,'name',coalesce(m.display_name,r.display_name),'plato',coalesce(m.plato_id,r.plato_id),'started',r.started_at,'mine',r.player_id=me,
 'defenses',(select count(*) from rewards.king_requests q where q.defender_reign=r.id and q.state='played' and q.winner_id=r.player_id)) from rewards.king_reigns r left join lateral (select x.display_name,x.plato_id from rewards.cm154_members() x where x.member_id=r.player_id limit 1) m on true where ended_at is null),
 'tomorrow_count',(select count(*) from rewards.king_requests where day=d+1 and state='queued'),
 'my_request',(select jsonb_build_object('id',id,'state',state,'position',position) from rewards.king_requests where day=d+1 and challenger_id=me),
 'next',(select jsonb_build_object('id',q.id,'day',q.day,'position',q.position,'name',q.challenger_name,'plato',q.challenger_plato) from rewards.king_requests q where q.state='queued' and q.day<=d order by q.day,q.position limit 1),
 'queue',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'day',q.day,'position',q.position,'name',q.challenger_name,'plato',q.challenger_plato,'state',q.state,'mine',q.challenger_id=me,'score',q.score,'winner',case when q.winner_id=q.challenger_id then q.challenger_name else r.display_name end,'defender',r.display_name) order by q.day,q.position) from (select * from rewards.king_requests where day between d-7 and d+1 or (p_owner and state='queued') order by day desc,position limit 200) q left join rewards.king_reigns r on r.id=q.defender_reign),'[]'::jsonb),
 'history',coalesce((select jsonb_agg(jsonb_build_object('name',r.display_name,'plato',r.plato_id,'started',r.started_at,'ended',r.ended_at) order by r.started_at desc) from (select * from rewards.king_reigns order by started_at desc limit 50) r),'[]'::jsonb),
 'ranking',coalesce((select jsonb_agg(z order by z.seconds30 desc,z.plato) from (
 select (array_agg(r.display_name order by r.started_at desc))[1] as name,(array_agg(r.plato_id order by r.started_at desc))[1] as plato,
 floor(sum(greatest(0,extract(epoch from least(coalesce(r.ended_at,now()),now())-greatest(r.started_at,now()-interval '7 days')))))::bigint as seconds7,
 floor(sum(greatest(0,extract(epoch from least(coalesce(r.ended_at,now()),now())-greatest(r.started_at,now()-interval '30 days')))))::bigint as seconds30,
 floor(max(extract(epoch from coalesce(r.ended_at,now())-r.started_at)))::bigint as best
 from rewards.king_reigns r group by r.player_id order by seconds30 desc,plato limit 50) z),'[]'::jsonb));
end $$;
create function public.rewards_king_join(p_day date) returns uuid
language plpgsql security definer set search_path='pg_catalog' as $$
declare me uuid:=rewards.cm154_require_member(); cfg rewards.king_settings%rowtype; m record; rid uuid; pos integer;
begin
 select * into strict cfg from rewards.king_settings for update;
 if not cfg.enabled or not rewards.report_mode_is_active() then raise exception 'king_closed'; end if;
 if p_day is distinct from rewards.ac_day()+1 then raise exception 'king_tomorrow_only'; end if;
 if not exists(select 1 from rewards.king_reigns where ended_at is null) then raise exception 'king_not_started'; end if;
 if exists(select 1 from rewards.king_reigns where ended_at is null and player_id=me) then raise exception 'king_current_cannot_join'; end if;
 select id into rid from rewards.king_requests where day=p_day and challenger_id=me;
 if found then return rid; end if;
 if (select count(*) from rewards.king_requests where day=p_day and state='queued')>=cfg.daily_capacity then raise exception 'king_full'; end if;
 select * into strict m from rewards.cm154_members() where member_id=me;
 select coalesce(max(position),0)+1 into pos from rewards.king_requests where day=p_day;
 insert into rewards.king_requests(day,position,challenger_id,challenger_name,challenger_plato) values(p_day,pos,me,coalesce(nullif(m.display_name,''),m.plato_id),m.plato_id) returning id into rid;
 return rid;
end $$;
create function public.rewards_king_cancel(p_request uuid) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare me uuid:=rewards.cm154_require_member();
begin
 perform 1 from rewards.king_settings for update;
 update rewards.king_requests set state='cancelled',resolved_at=clock_timestamp() where id=p_request and challenger_id=me and state='queued' and day=rewards.ac_day()+1;
 if not found then raise exception 'king_cancel_unavailable'; end if;
end $$;
create function public.rewards_king_config(p_enabled boolean,p_capacity integer,p_rules text) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner();
begin
 perform 1 from rewards.king_settings for update;
 if p_enabled is null or p_capacity is null or p_capacity not between 1 and 20 or p_rules is null or length(btrim(p_rules))>2000 then raise exception 'king_invalid_config'; end if;
 if p_enabled and (not exists(select 1 from rewards.king_reigns where ended_at is null) or btrim(p_rules)='' or (select win_min is null or win_max is null from rewards.king_settings)) then raise exception 'king_initial_and_rules_required'; end if;
 if p_capacity<(select count(*) from rewards.king_requests where day=rewards.ac_day()+1 and state='queued') then raise exception 'king_existing_capacity'; end if;
 update rewards.king_settings set enabled=p_enabled,daily_capacity=p_capacity,rules=btrim(p_rules);
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.config','king_settings','Owner configuration',jsonb_build_object('enabled',p_enabled,'capacity',p_capacity,'rules',p_rules));
end $$;
create function public.rewards_king_start(p_plato text) returns uuid
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); m record; rid uuid;
begin
 perform 1 from rewards.king_settings for update;
 if exists(select 1 from rewards.king_reigns) then raise exception 'king_already_started'; end if;
 select * into strict m from private.cm113_manual_target(p_plato);
 insert into rewards.king_reigns(player_id,display_name,plato_id) values(m.player_id,m.display_name,m.normalized_id) returning id into rid;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) values(actor,'king.start','king_reign',rid,'First crown confirmed by owner');
 return rid;
end $$;
create function public.rewards_king_resolve(p_request uuid,p_expected_reign uuid,p_action text,p_score text,p_reason text) returns void
language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); cfg rewards.king_settings%rowtype; q rewards.king_requests%rowtype; k rewards.king_reigns%rowtype; winner uuid; at_time timestamptz; pts text[]; a integer; b integer;
begin
 select * into strict cfg from rewards.king_settings for update;
 if not cfg.enabled or not rewards.report_mode_is_active() then raise exception 'king_closed'; end if;
 select * into strict k from rewards.king_reigns where ended_at is null;
 if k.id is distinct from p_expected_reign then raise exception 'king_stale_crown'; end if;
 select * into q from rewards.king_requests where state='queued' and day<=rewards.ac_day() order by day,position limit 1 for update;
 if not found or q.id is distinct from p_request then raise exception 'king_not_next'; end if;
 if p_action is null or p_action not in ('defender','challenger','void') then raise exception 'king_invalid_result'; end if;
 if p_action='void' then
 if nullif(btrim(p_reason),'') is null or length(p_reason)>500 then raise exception 'king_reason_required'; end if;
 update rewards.king_requests set state='void',defender_reign=k.id,reason=btrim(p_reason),resolved_at=clock_timestamp(),resolved_by=actor where id=q.id;
 else
 if p_score is null or p_score !~ '^[0-7]-[0-7]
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
revoke all on function public.rewards_king_state(boolean),public.rewards_king_join(date),public.rewards_king_cancel(uuid),public.rewards_king_config(boolean,integer,text),public.rewards_king_start(text),public.rewards_king_resolve(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.rewards_king_state(boolean),public.rewards_king_join(date),public.rewards_king_cancel(uuid),public.rewards_king_config(boolean,integer,text),public.rewards_king_start(text),public.rewards_king_resolve(uuid,uuid,text,text,text) to authenticated;

-- Configurable match scoring, with no silent assumption of league rules.
create function public.rewards_king_score_config(p_min integer,p_max integer) returns void
language plpgsql security definer set search_path='pg_catalog' as $
declare actor uuid:=private.cm113_assert_owner();
begin
 perform 1 from rewards.king_settings for update;
 if p_min is null or p_max is null or p_min not between 1 and 7 or p_max not between p_min and 7 then raise exception 'king_invalid_score'; end if;
 if exists(select 1 from rewards.king_settings where enabled) or exists(select 1 from rewards.king_requests where state in ('queued','played')) then raise exception 'king_score_policy_locked'; end if;
 update rewards.king_settings set win_min=p_min,win_max=p_max;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.score_config','king_settings','Owner confirmed match score rule',jsonb_build_object('min',p_min,'max',p_max));
end $;
create table rewards.king_reward_policy (
 singleton boolean primary key default true check(singleton),
 approved_at timestamptz, approved_by uuid, payments_enabled boolean not null default false,
 capture integer not null default 20 check(capture between 0 and 1000),
 defense integer not null default 10 check(defense between 0 and 1000),
 three_defenses integer not null default 10 check(three_defenses between 0 and 1000),
 seven_days integer not null default 25 check(seven_days between 0 and 1000),
 fifteen_days integer not null default 50 check(fifteen_days between 0 and 1000),
 thirty_days integer not null default 100 check(thirty_days between 0 and 1000),
 check(not payments_enabled or approved_at is not null)
);
insert into rewards.king_reward_policy default values;
create table rewards.king_reward_payments (
 award_key text primary key, player_id uuid not null references rewards.players(id),
 points integer not null check(points>0), paid_at timestamptz not null default clock_timestamp(), actor uuid not null,
 transaction_id uuid not null unique
);
alter table rewards.king_reward_policy enable row level security;
alter table rewards.king_reward_payments enable row level security;
revoke all on rewards.king_reward_policy,rewards.king_reward_payments from public,anon,authenticated;
create function public.rewards_king_reward_config(p_capture integer,p_defense integer,p_three integer,p_seven integer,p_fifteen integer,p_thirty integer,p_payments boolean) returns void
language plpgsql security definer set search_path='pg_catalog' as $
declare actor uuid:=private.cm113_assert_owner(); cfg rewards.king_reward_policy%rowtype;
begin
 perform 1 from rewards.king_settings for update;
 select * into strict cfg from rewards.king_reward_policy for update;
 if p_payments is null or exists(select 1 from unnest(array[p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty]) x where x is null or x not between 0 and 1000) then raise exception 'king_invalid_rewards'; end if;
 if cfg.approved_at is not null then
  if row(cfg.capture,cfg.defense,cfg.three_defenses,cfg.seven_days,cfg.fifteen_days,cfg.thirty_days) is distinct from row(p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty) then raise exception 'king_reward_policy_locked'; end if;
  update rewards.king_reward_policy set payments_enabled=p_payments;
 else
  if p_payments and exists(select 1 from rewards.king_reigns) then raise exception 'king_reward_policy_before_start'; end if;
  update rewards.king_reward_policy set capture=p_capture,defense=p_defense,three_defenses=p_three,seven_days=p_seven,fifteen_days=p_fifteen,thirty_days=p_thirty,payments_enabled=p_payments,approved_at=case when p_payments then clock_timestamp() end,approved_by=case when p_payments then actor end;
 end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,reason,details) values(actor,'king.reward_config','king_reward_policy','Owner reward configuration',jsonb_build_object('payments_enabled',p_payments,'amounts',array[p_capture,p_defense,p_three,p_seven,p_fifteen,p_thirty]));
end $;
-- One entitlement per capture, each defense, one three-defense bonus per reign,
-- and each elapsed-time milestone once per continuous reign. Inaugural champion included.
create function rewards.king_reward_candidates() returns table(award_key text,player_id uuid,display_name text,plato_id text,kind text,points integer,earned_at timestamptz)
language sql stable set search_path='pg_catalog' as $
 with cfg as (select * from rewards.king_reward_policy where approved_at is not null),
 all_awards as (
 select 'capture:'||r.id::text as award_key,r.player_id,r.display_name,r.plato_id,'capture'::text as kind,c.capture as points,r.started_at as earned_at
 from rewards.king_reigns r cross join cfg c where r.started_at>=c.approved_at
 union all
 select 'defense:'||q.id::text,r.player_id,r.display_name,r.plato_id,'defense',c.defense,q.resolved_at
 from rewards.king_requests q join rewards.king_reigns r on r.id=q.defender_reign cross join cfg c
 where q.state='played' and q.winner_id=r.player_id and r.started_at>=c.approved_at
 union all
 select 'three:'||r.id::text,r.player_id,r.display_name,r.plato_id,'three',c.three_defenses,d.at
 from rewards.king_reigns r cross join cfg c cross join lateral
 (select q.resolved_at as at from rewards.king_requests q where q.defender_reign=r.id and q.state='played' and q.winner_id=r.player_id order by q.resolved_at,q.id offset 2 limit 1) d
 where r.started_at>=c.approved_at
 union all
 select m.kind||':'||r.id::text,r.player_id,r.display_name,r.plato_id,m.kind,m.points,r.started_at+make_interval(hours=>m.days*24)
 from rewards.king_reigns r cross join cfg c cross join lateral (values('seven',7,c.seven_days),('fifteen',15,c.fifteen_days),('thirty',30,c.thirty_days)) m(kind,days,points)
 where r.started_at>=c.approved_at and coalesce(r.ended_at,now())>=r.started_at+make_interval(hours=>m.days*24)
 ) select * from all_awards where points>0
$;
revoke all on function rewards.king_reward_candidates() from public,anon,authenticated;
create function public.rewards_king_rewards_state() returns jsonb
language plpgsql stable security definer set search_path='pg_catalog' as $
begin
 perform private.cm113_assert_owner();
 return jsonb_build_object('policy',(select jsonb_build_object('approved',approved_at is not null,'payments_enabled',payments_enabled,'capture',capture,'defense',defense,'three',three_defenses,'seven',seven_days,'fifteen',fifteen_days,'thirty',thirty_days) from rewards.king_reward_policy),
 'pending',coalesce((select jsonb_agg(z order by z.earned_at,z.award_key) from (select c.award_key,c.display_name,c.plato_id,c.kind,c.points,c.earned_at from rewards.king_reward_candidates() c where not exists(select 1 from rewards.king_reward_payments p where p.award_key=c.award_key) order by c.earned_at,c.award_key limit 100) z),'[]'::jsonb),
 'paid',coalesce((select jsonb_agg(z order by z.paid_at desc) from (select p.award_key,c.display_name,c.plato_id,c.kind,p.points,p.paid_at from rewards.king_reward_payments p join rewards.king_reward_candidates() c on c.award_key=p.award_key order by p.paid_at desc limit 100) z),'[]'::jsonb));
end $;
create function public.rewards_king_reward_pay(p_key text,p_expected_points integer) returns uuid
language plpgsql security definer set search_path='pg_catalog' as $
declare actor uuid:=private.cm113_assert_owner(); a record; eid uuid; tid uuid; prior rewards.king_reward_payments%rowtype;
begin
 perform 1 from rewards.king_settings for update;
 perform 1 from rewards.king_reward_policy for update;
 select * into prior from rewards.king_reward_payments where award_key=p_key;
 if found then
  if prior.points is distinct from p_expected_points then raise exception 'king_reward_changed'; end if;
  return prior.transaction_id;
 end if;
 if not exists(select 1 from rewards.king_reward_policy where approved_at is not null and payments_enabled) or not rewards.report_mode_is_active() then raise exception 'king_rewards_paused'; end if;
 select * into a from rewards.king_reward_candidates() where award_key=p_key;
 if not found or p_expected_points is distinct from a.points then raise exception 'king_reward_changed'; end if;
 if not exists(select 1 from rewards.cm154_members() where member_id=a.player_id) then raise exception 'king_inactive_player'; end if;
 insert into rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status) values(a.player_id,'challenge_award','king:'||p_key,clock_timestamp(),rewards.ac_day(),'king:'||p_key,'eligible') returning id into eid;
 insert into rewards.cm113_event_details(event_id,player_id,public_title,public_note) values(eid,a.player_id,'پادشاه پلاتولند – تخته‌نرد',case a.kind when 'capture' then 'تصاحب تاج' when 'defense' then 'دفاع موفق' when 'three' then 'سه دفاع موفق در یک دوره' when 'seven' then 'هفت روز پادشاهی' when 'fifteen' then 'پانزده روز پادشاهی' else 'سی روز پادشاهی' end);
 tid:=rewards.post_delta(a.player_id,'king-award:'||p_key,a.points,a.points,0,0,'پادشاه پلاتولند',actor,eid,null);
 insert into rewards.king_reward_payments(award_key,player_id,points,actor,transaction_id) values(p_key,a.player_id,a.points,actor,tid);
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.reward_pay','point_transaction',tid,'Owner confirmed crown award',jsonb_build_object('award_key',p_key,'points',a.points,'player_id',a.player_id));
 return tid;
end $;
-- Explicit completed calendar interval, Tehran midnight; ties share a rank.
create function public.rewards_king_period(p_start date,p_end date) returns jsonb
language plpgsql stable security definer set search_path='pg_catalog' as $
declare a timestamptz; b timestamptz;
begin
 perform private.cm113_assert_owner();
 if p_start is null or p_end is null or p_end<=p_start or p_end-p_start>31 or p_end>rewards.ac_day() then raise exception 'king_invalid_period'; end if;
 a:=p_start::timestamp at time zone 'Asia/Tehran'; b:=p_end::timestamp at time zone 'Asia/Tehran';
 return coalesce((select jsonb_agg(z order by z.place,z.plato) from (
 select dense_rank() over(order by totals.seconds desc) as place,totals.* from (
 select (array_agg(r.display_name order by r.started_at desc))[1] as name,(array_agg(r.plato_id order by r.started_at desc))[1] as plato,
 sum(extract(epoch from least(coalesce(r.ended_at,b),b)-greatest(r.started_at,a)))::bigint as seconds
 from rewards.king_reigns r where r.started_at<b and coalesce(r.ended_at,b)>a group by r.player_id) totals) z),'[]'::jsonb);
end $;
revoke all on function public.rewards_king_score_config(integer,integer),public.rewards_king_reward_config(integer,integer,integer,integer,integer,integer,boolean),public.rewards_king_rewards_state(),public.rewards_king_reward_pay(text,integer),public.rewards_king_period(date,date) from public,anon,authenticated;
grant execute on function public.rewards_king_score_config(integer,integer),public.rewards_king_reward_config(integer,integer,integer,integer,integer,integer,boolean),public.rewards_king_rewards_state(),public.rewards_king_reward_pay(text,integer),public.rewards_king_period(date,date) to authenticated;
commit;
 or cfg.win_min is null or cfg.win_max is null then raise exception 'king_score_required'; end if;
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
revoke all on function public.rewards_king_state(boolean),public.rewards_king_join(date),public.rewards_king_cancel(uuid),public.rewards_king_config(boolean,integer,text),public.rewards_king_start(text),public.rewards_king_resolve(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.rewards_king_state(boolean),public.rewards_king_join(date),public.rewards_king_cancel(uuid),public.rewards_king_config(boolean,integer,text),public.rewards_king_start(text),public.rewards_king_resolve(uuid,uuid,text,text,text) to authenticated;
commit;
