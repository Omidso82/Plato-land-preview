begin;
-- R11: isolated crown result operator permission. No grant created by migration.
create table rewards.king_result_operators (
 id uuid primary key default gen_random_uuid(), account_id uuid not null,
 plato_id text not null, display_name text not null, granted_by uuid not null,
 granted_at timestamptz not null default clock_timestamp(), revoked_at timestamptz, revoked_by uuid,
 check ((revoked_at is null)=(revoked_by is null))
);
create unique index king_result_operator_active on rewards.king_result_operators(account_id) where revoked_at is null;
alter table rewards.king_result_operators enable row level security;
revoke all on rewards.king_result_operators from public, anon, authenticated, service_role;
create function rewards.king_operator_actor() returns uuid language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=rewards.current_actor();
begin
 if actor is null or (select count(*) from rewards.cm154_members() where account_id=actor)<>1 then raise exception 'king_results_access_denied' using errcode='42501';end if;
 perform 1 from rewards.king_result_operators where account_id=actor and revoked_at is null for share;
 if not found then raise exception 'king_results_access_denied' using errcode='42501';end if;
 return actor;
end$$;
revoke all on function rewards.king_operator_actor() from public,anon,authenticated,service_role;
create function public.rewards_king_results_access() returns boolean language sql stable security definer set search_path='pg_catalog' as $$
 select rewards.current_actor() is not null and (select count(*) from rewards.cm154_members() where account_id=rewards.current_actor())=1
 and exists(select 1 from rewards.king_result_operators where account_id=rewards.current_actor() and revoked_at is null)
$$;
create function public.rewards_king_results_grant(p_plato text) returns boolean language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); target record; gid uuid;
begin
 if p_plato is null or length(btrim(p_plato)) not between 1 and 80 then raise exception 'king_invalid_operator';end if;
 select * into target from rewards.cm154_members() where normalized_id=lower(btrim(p_plato));
 if not found or (select count(*) from rewards.cm154_members() where normalized_id=lower(btrim(p_plato)))<>1 or target.account_id=actor then raise exception 'king_invalid_operator';end if;
 insert into rewards.king_result_operators(account_id,plato_id,display_name,granted_by) values(target.account_id,target.plato_id,target.display_name,actor)
 on conflict (account_id) where revoked_at is null do nothing returning id into gid;
 if gid is null then return false;end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.results_grant','king_result_operator',gid,'Owner assigned limited king result operator',jsonb_build_object('target',target.account_id));
 return true;
end$$;
create function public.rewards_king_results_revoke(p_grant uuid) returns boolean language plpgsql security definer set search_path='pg_catalog' as $$
declare actor uuid:=private.cm113_assert_owner(); target uuid;
begin
 update rewards.king_result_operators set revoked_at=clock_timestamp(),revoked_by=actor where id=p_grant and revoked_at is null returning account_id into target;
 if not found then return false;end if;
 insert into rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) values(actor,'king.results_revoke','king_result_operator',p_grant,'Owner revoked limited king result operator',jsonb_build_object('target',target));
 return true;
end$$;
create function public.rewards_king_results_grants() returns jsonb language plpgsql security definer set search_path='pg_catalog' as $$
begin
 perform private.cm113_assert_owner();
 return coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'plato',g.plato_id,'name',g.display_name,'active',(select count(*) from rewards.cm154_members() m where m.account_id=g.account_id)=1) order by g.granted_at desc) from rewards.king_result_operators g where g.revoked_at is null),'[]'::jsonb);
end$$;
revoke all on function public.rewards_king_results_access(),public.rewards_king_results_grant(text),public.rewards_king_results_revoke(uuid),public.rewards_king_results_grants() from public,anon,authenticated,service_role;
grant execute on function public.rewards_king_results_access(),public.rewards_king_results_grant(text),public.rewards_king_results_revoke(uuid),public.rewards_king_results_grants() to authenticated;
-- Safe public projection only: no IDs, private registration roster, queue, rules or rewards.
create function public.plato_king_public_summary() returns jsonb language sql stable security definer set search_path='pg_catalog' as $$
 select jsonb_build_object('visible',o.status<>'draft' or k.enabled,'status',o.status,'match_day',o.match_day,'opening_capacity',o.capacity,
 'opening_count',(select count(*) from rewards.king_opening_entries where cancelled_at is null),
 'can_join',o.status='open' and o.match_day=rewards.ac_day()+1 and rewards.report_mode_is_active(),
 'enabled',k.enabled and rewards.report_mode_is_active(),'day',rewards.ac_day(),'daily_capacity',k.daily_capacity,
 'tomorrow_count',(select count(*) from rewards.king_requests where day=rewards.ac_day()+1 and state='queued'),
 'king_name',(select r.display_name from rewards.king_reigns r where ended_at is null))
 from rewards.king_opening o cross join rewards.king_settings k where o.status<>'draft' or k.enabled
$$;
revoke all on function public.plato_king_public_summary() from public,anon,authenticated,service_role;
grant execute on function public.plato_king_public_summary() to anon,authenticated;
CREATE OR REPLACE FUNCTION public.rewards_king_state(p_owner boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare me uuid; d date:=rewards.ac_day(); cfg rewards.king_settings%rowtype;
begin
 if p_owner then begin perform private.cm113_assert_owner(); exception when insufficient_privilege then perform rewards.king_operator_actor(); me:=rewards.cm154_require_member(); end; else me:=rewards.cm154_require_member(); end if;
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
end $function$
;
CREATE OR REPLACE FUNCTION public.rewards_king_opening_state(p_owner boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare me uuid; o rewards.king_opening%rowtype; d date:=rewards.ac_day();
begin
 if p_owner then begin perform private.cm113_assert_owner(); exception when insufficient_privilege then perform rewards.king_operator_actor(); me:=rewards.cm154_require_member(); end; else me:=rewards.cm154_require_member(); end if;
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
end$function$
;
CREATE OR REPLACE FUNCTION public.rewards_king_opening_result(p_match uuid, p_a integer, p_b integer, p_revision integer, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare actor uuid; delegated boolean:=false; o rewards.king_opening%rowtype; m rewards.king_opening_matches%rowtype; w uuid; e rewards.king_opening_entries%rowtype; old_w uuid;
begin
 begin actor:=private.cm113_assert_owner(); exception when insufficient_privilege then actor:=rewards.king_operator_actor(); delegated:=true; end;
 perform 1 from rewards.king_settings for update;
 select * into strict o from rewards.king_opening;
 if o.status<>'playing' or o.match_day>rewards.ac_day() or not rewards.report_mode_is_active() then raise exception 'king_opening_closed';end if;
 select * into strict m from rewards.king_opening_matches where id=p_match for update;
 if delegated and (m.state<>'ready' or p_reason is not null or exists(select 1 from rewards.cm154_members() where account_id=actor and member_id in (m.a,m.b))) then raise exception 'king_results_access_denied' using errcode='42501';end if;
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
end$function$
;
CREATE OR REPLACE FUNCTION public.rewards_king_resolve(p_request uuid, p_expected_reign uuid, p_action text, p_score text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare actor uuid; delegated boolean:=false; cfg rewards.king_settings%rowtype; q rewards.king_requests%rowtype; k rewards.king_reigns%rowtype; winner uuid; at_time timestamptz; pts text[]; a integer; b integer;
begin
 begin actor:=private.cm113_assert_owner(); exception when insufficient_privilege then actor:=rewards.king_operator_actor(); delegated:=true; end;
 select * into strict cfg from rewards.king_settings for update;
 if not cfg.enabled or not rewards.report_mode_is_active() then raise exception 'king_closed'; end if;
 select * into strict k from rewards.king_reigns where ended_at is null;
 if k.id is distinct from p_expected_reign then raise exception 'king_stale_crown'; end if;
 select * into q from rewards.king_requests where state='queued' and day<=rewards.ac_day() order by day,position limit 1 for update;
 if not found or q.id is distinct from p_request then raise exception 'king_not_next'; end if;
 if not exists(select 1 from rewards.king_daily_draws where day=q.day) then raise exception 'king_draw_required';end if;
 if p_action is null or p_action not in ('defender','challenger','void') then raise exception 'king_invalid_result'; end if;
 if delegated and (p_action='void' or p_reason is not null or exists(select 1 from rewards.cm154_members() where account_id=actor and member_id in (q.challenger_id,k.player_id))) then raise exception 'king_results_access_denied' using errcode='42501';end if;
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
end $function$
;

commit;
