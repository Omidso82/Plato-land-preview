begin;
-- Independent permanent Backgammon crown. Disabled until explicit owner activation.
create table rewards.king_settings (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 daily_capacity integer not null default 5 check(daily_capacity between 1 and 20),
 rules text not null default '' check(length(rules)<=2000)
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
 return jsonb_build_object('enabled',cfg.enabled,'capacity',cfg.daily_capacity,'rules',cfg.rules,'day',d,
 'king',(select jsonb_build_object('id',r.id,'name',r.display_name,'plato',r.plato_id,'started',r.started_at,'mine',r.player_id=me,
 'defenses',(select count(*) from rewards.king_requests q where q.defender_reign=r.id and q.state='played' and q.winner_id=r.player_id)) from rewards.king_reigns r where ended_at is null),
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
 if p_enabled and (not exists(select 1 from rewards.king_reigns where ended_at is null) or btrim(p_rules)='') then raise exception 'king_initial_and_rules_required'; end if;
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
declare actor uuid:=private.cm113_assert_owner(); cfg rewards.king_settings%rowtype; q rewards.king_requests%rowtype; k rewards.king_reigns%rowtype; winner uuid; at_time timestamptz;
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
 if nullif(btrim(p_score),'') is null or length(p_score)>80 then raise exception 'king_score_required'; end if;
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
