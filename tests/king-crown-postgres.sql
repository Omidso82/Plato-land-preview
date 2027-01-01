\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
-- Mirror production's explicit service_role default EXECUTE on public RPCs.
alter default privileges in schema public grant execute on functions to service_role;
create schema rewards;
create schema private;
create table rewards.players(id uuid primary key);
create table rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
create function rewards.ac_day() returns date language sql stable as $$ select current_setting('king.test_day')::date $$;
create function rewards.report_mode_is_active() returns boolean language sql stable as $$ select true $$;
create table rewards.fixture_owner_permission(id integer primary key);
insert into rewards.fixture_owner_permission values(1);
-- Mirror production's required permission-row lock, not a pure stub.
create function private.cm113_assert_owner() returns uuid language plpgsql as $$begin if current_setting('king.test_actor')<>'owner' then raise exception 'Owner required' using errcode='42501';end if;perform 1 from rewards.fixture_owner_permission where id=1 for share;return '00000000-0000-0000-0000-000000000099';end$$;
insert into rewards.players select ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,8) i;
create function rewards.cm154_members() returns table(member_id uuid,display_name text,plato_id text,account_id uuid,normalized_id text) language sql stable as $fixture$ select id,'Player '||right(id::text,2),'P'||right(id::text,2),id,lower('P'||right(id::text,2)) from rewards.players $fixture$;
create function rewards.cm154_require_member() returns uuid language sql stable as $$ select ('00000000-0000-0000-0000-'||lpad(current_setting('king.test_actor'),12,'0'))::uuid $$;
create function private.cm113_manual_target(p_plato text) returns table(player_id uuid,display_name text,normalized_id text) language sql as $$select member_id,display_name,plato_id from rewards.cm154_members() where plato_id=p_plato$$;
create table rewards.activity_events(id uuid primary key default gen_random_uuid(),player_id uuid,event_type text,event_key text unique,occurred_at timestamptz,activity_date date,source_ref text,status text);
create table rewards.cm113_event_details(event_id uuid primary key,player_id uuid,public_title text,public_note text);
create table rewards.test_ledger(id uuid primary key default gen_random_uuid(),player_id uuid,operation_key text unique,points bigint);
create function rewards.post_delta(p_player uuid,p_key text,p_earned bigint,p_available bigint,p_reserved bigint,p_spent bigint,p_reason text,p_actor uuid,p_event uuid,p_version uuid) returns uuid language sql as $$insert into rewards.test_ledger(player_id,operation_key,points) values(p_player,p_key,p_earned) returning id$$;
\ir ../supabase/migrations/20270101150000_king_crown.sql
-- Reproduce the production PostgREST STABLE transaction lock error before fixing it.
begin read only;
do $$
declare rejected integer:=0;
begin
 perform set_config('king.test_actor','owner',true);
 perform set_config('king.test_day','2027-01-02',true);
 begin perform public.rewards_king_state(true); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 begin perform public.rewards_king_rewards_state(); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 begin perform public.rewards_king_period('2027-01-01','2027-01-02'); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 if rejected<>3 then raise exception 'expected three production lock failures, got %',rejected;end if;
end $$;
rollback;
select 'KING_OWNER_LOCK_REPRODUCED' as result;
\ir ../supabase/migrations/20270101170000_king_owner_rpc_lock_volatility.sql
-- POST /rpc now receives read-write mode by volatility; only SELECT and ACL locks occur.
begin;
set local role authenticated;
do $$
begin
 perform set_config('king.test_actor','owner',true);
 perform set_config('king.test_day','2027-01-02',true);
 if (public.rewards_king_state(true)->>'enabled')::boolean then raise exception 'unexpected activation';end if;
 if (public.rewards_king_rewards_state()->'policy'->>'payments_enabled')::boolean then raise exception 'unexpected payout';end if;
 perform public.rewards_king_period('2027-01-01','2027-01-02');
 perform set_config('king.test_actor','2',true);
 begin perform public.rewards_king_state(true); raise exception 'member owner read accepted';exception when insufficient_privilege then null;end;
 begin perform public.rewards_king_rewards_state(); raise exception 'member reward read accepted';exception when insufficient_privilege then null;end;
 begin perform public.rewards_king_period('2027-01-01','2027-01-02'); raise exception 'member period read accepted';exception when insufficient_privilege then null;end;
 if (public.rewards_king_state(false)->>'enabled')::boolean then raise exception 'member state failed';end if;
end $$;
rollback;
do $$
begin
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('rewards_king_state','rewards_king_rewards_state','rewards_king_period') and p.provolatile='v')<>3 then raise exception 'wrong RPC volatility';end if;
 if exists(select 1 from rewards.king_reigns) or exists(select 1 from rewards.king_requests) or exists(select 1 from rewards.king_reward_payments) then raise exception 'read caused data changes';end if;
end $$;
select 'KING_OWNER_LOCK_RPC_PASS' as result;
DO $$
declare state jsonb; old_king uuid; new_king uuid; first_id uuid; second_id uuid; i int; rejected boolean;
begin
 perform set_config('king.test_day','2027-01-02',false);
 perform set_config('king.test_actor','owner',false);
 if (public.rewards_king_state(true)->>'enabled')::boolean then raise exception 'must start off'; end if;
 perform public.rewards_king_score_config(5,7);
 perform public.rewards_king_reward_config(20,10,10,25,50,100,false);
 if (public.rewards_king_rewards_state()->'policy'->>'approved')::boolean then raise exception 'draft approved';end if;
 perform public.rewards_king_reward_config(20,10,10,25,50,100,true);
 perform public.rewards_king_start('P01');
 perform public.rewards_king_config(true,5,'Fixture match rules');
 old_king:=(public.rewards_king_state(true)->'king'->>'id')::uuid;
 for i in 2..6 loop
  perform set_config('king.test_actor',i::text,false);
  perform public.rewards_king_join('2027-01-03');
 end loop;
 perform set_config('king.test_actor','2',false);
 first_id:=public.rewards_king_join('2027-01-03');
 if (select count(*) from rewards.king_requests)<>5 then raise exception 'duplicate registration'; end if;
 perform set_config('king.test_actor','7',false);
 rejected:=false;begin perform public.rewards_king_join('2027-01-03'); exception when others then if sqlerrm='king_full' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'sixth accepted';end if;
 rejected:=false;begin perform public.rewards_king_config(false,5,'x');exception when insufficient_privilege then rejected:=true;end;
 if not rejected then raise exception 'member config accepted';end if;
 if has_function_privilege('anon','public.rewards_king_join(date)','execute') or has_table_privilege('authenticated','rewards.king_requests','insert') then raise exception 'unsafe ACL';end if;
 perform set_config('king.test_actor','owner',false);
 rejected:=false;begin perform public.rewards_king_resolve(first_id,old_king,'challenger','5-3',null);exception when others then if sqlerrm='king_not_next' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'future result accepted';end if;
 perform set_config('king.test_day','2027-01-03',false);
 state:=public.rewards_king_state(true);
 if state->'next'->>'id'<>first_id::text then raise exception 'wrong queue';end if;
 select id into second_id from rewards.king_requests where position=2;
 rejected:=false;begin perform public.rewards_king_resolve(second_id,old_king,'challenger','5-3',null);exception when others then if sqlerrm='king_not_next' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'out of order';end if;
 rejected:=false;begin perform public.rewards_king_resolve(first_id,old_king,'challenger','5-3',null);exception when others then if sqlerrm='king_invalid_score' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'wrong winner accepted';end if;
 perform public.rewards_king_resolve(first_id,old_king,'challenger','3-5',null);
 state:=public.rewards_king_state(true);new_king:=(state->'king'->>'id')::uuid;
 if new_king=old_king or state->'king'->>'plato'<>'P02' or state->'next'->>'id'<>second_id::text then raise exception 'transfer failed';end if;
 rejected:=false;begin perform public.rewards_king_resolve(second_id,old_king,'defender','5-3',null);exception when others then if sqlerrm='king_stale_crown' then rejected:=true;else raise;end if;end;
 if not rejected then raise exception 'stale crown accepted';end if;
 perform public.rewards_king_resolve(second_id,new_king,'defender','5-3',null);
 if (public.rewards_king_state(true)->'king'->>'defenses')::int<>1 then raise exception 'defense incorrect';end if;
 for i in 3..5 loop
 select id into second_id from rewards.king_requests where position=i;
 perform public.rewards_king_resolve(second_id,new_king,'defender','5-3',null);
 end loop;
 perform set_config('king.test_day','2027-01-04',false);
 if (public.rewards_king_state(true)->'king'->>'id')::uuid<>new_king then raise exception 'crown reset';end if;
 perform set_config('king.test_actor','1',false);
 perform public.rewards_king_join('2027-01-05');
 if (public.rewards_king_state(false)->'my_request'->>'state')<>'queued' then raise exception 'former king cannot re-enter';end if;
end $$;
DO $$
declare k text; amt int; a uuid; b uuid; blocked boolean; n int;
begin
 perform set_config('king.test_actor','owner',false);
 if (select count(*) from rewards.test_ledger)<>0 then raise exception 'automatic payment';end if;
 if (select count(*) from rewards.king_reward_candidates() where kind='capture')<>2 or (select count(*) from rewards.king_reward_candidates() where kind='defense')<>4 or (select count(*) from rewards.king_reward_candidates() where kind='three')<>1 then raise exception 'wrong candidate count';end if;
 select award_key,points into k,amt from rewards.king_reward_candidates() where kind='three';
 blocked:=false;begin perform public.rewards_king_reward_pay(k,amt+1);exception when others then if sqlerrm='king_reward_changed' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'wrong points accepted';end if;
 perform set_config('king.test_actor','2',false);
 blocked:=false;begin perform public.rewards_king_reward_pay(k,amt);exception when insufficient_privilege then blocked:=true;end;
 if not blocked then raise exception 'member payment accepted';end if;
 perform set_config('king.test_actor','owner',false);
 a:=public.rewards_king_reward_pay(k,amt);b:=public.rewards_king_reward_pay(k,amt);
 if a<>b or (select count(*) from rewards.test_ledger)<>1 or (select sum(points) from rewards.test_ledger)<>10 then raise exception 'duplicate payout';end if;
 perform public.rewards_king_reward_config(20,10,10,25,50,100,false);
 select award_key,points into k,amt from rewards.king_reward_candidates() where kind='capture' order by earned_at limit 1;
 blocked:=false;begin perform public.rewards_king_reward_pay(k,amt);exception when others then if sqlerrm='king_rewards_paused' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'paused payout accepted';end if;
 if has_function_privilege('anon','public.rewards_king_reward_pay(text,integer)','execute') or has_table_privilege('authenticated','rewards.king_reward_payments','insert') then raise exception 'unsafe reward ACL';end if;
 -- Synthetic time-travel only in test DB. Reward milestones and period boundaries.
 update rewards.king_reward_policy set approved_at=now()-interval '40 days';
 update rewards.king_reigns set started_at=now()-interval '31 days' where ended_at is null;
 if (select count(*) from rewards.king_reward_candidates() where kind in ('seven','fifteen','thirty'))<>3 then raise exception 'milestone calculation';end if;
 perform set_config('king.test_day', ((now() AT TIME ZONE 'Asia/Tehran')::date)::text,false);
 if jsonb_array_length(public.rewards_king_period(rewards.ac_day()-7,rewards.ac_day()))=0 then raise exception 'period empty';end if;
end $$;
select 'KING_CROWN_POSTGRES_PASS' as result;
DO $q$
begin
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'rewards_king_%' and has_function_privilege('service_role',p.oid,'execute')) then raise exception 'service role RPC access';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='rewards' and c.relname like 'king_%' and c.relkind='r' and has_table_privilege('service_role',c.oid,'insert')) then raise exception 'service role table write';end if;
end $q$;
select 'KING_R02_REWARDS_PASS' as result;

-- R08 uses a fresh synthetic contest after the earlier regression suite.
truncate rewards.king_requests,rewards.king_reigns,rewards.king_reward_payments;
truncate rewards.test_ledger,rewards.activity_events,rewards.cm113_event_details;
update rewards.king_settings set enabled=false,win_min=null,win_max=null,rules='',daily_capacity=5;
update rewards.king_reward_policy set approved_at=null,approved_by=null,payments_enabled=false;
insert into rewards.players select ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid from generate_series(9,32) i;
\ir ../supabase/migrations/20270102100000_king_opening_daily_draw.sql
\ir ../supabase/migrations/20270102110000_king_opening_safeupdate.sql
DO $$ declare f text; stmt text; n int:=0; begin
 for f in select pg_get_functiondef(p.oid) from pg_proc p join pg_namespace ns on ns.oid=p.pronamespace where ns.nspname='public' and p.proname in ('rewards_king_opening_config','rewards_king_opening_draw','rewards_king_opening_result','rewards_king_config','rewards_king_reward_config') loop
  for stmt in select (regexp_matches(f,'(update rewards\.king_(?:opening|settings|reward_policy) set[^;]*;)', 'gi'))[1] loop
   n:=n+1; if stmt !~* 'where singleton;' then raise exception 'unscoped singleton update: %',stmt; end if;
  end loop;
 end loop;
 if n<>8 then raise exception 'expected eight scoped singleton writes, got %',n; end if;
end $$;
select 'KING_R09_SAFEUPDATE_SCOPE_PASS' as result;
DO $$
declare n int; i int; sz int; total int; m rewards.king_opening_matches%rowtype; parent rewards.king_opening_matches%rowtype; first_move boolean; original uuid; final_winner uuid; rejected boolean; random_seen boolean:=false; seeds uuid[];
begin
 for n in 2..32 loop
  truncate rewards.king_opening_matches,rewards.king_opening_entries,rewards.king_daily_draws,rewards.king_requests,rewards.king_reigns,rewards.king_reward_payments;
  update rewards.king_opening set status='draft',match_day=null,rounds=null,drawn_at=null,drawn_by=null,winner_id=null,capacity=6;
  update rewards.king_settings set enabled=false,daily_capacity=5,rules='',win_min=5,win_max=7;
  update rewards.king_reward_policy set approved_at=null,approved_by=null,payments_enabled=false;
  perform set_config('king.test_actor','owner',false);
  perform set_config('king.test_day','2027-01-02',false);
  perform public.rewards_king_opening_config('2027-01-03',n,'5–7 versus 0–4',true);
  perform public.rewards_king_reward_config(20,10,10,25,50,100,true);
  rejected:=false;begin perform public.rewards_king_start('P01');exception when others then if sqlerrm='king_opening_required' then rejected:=true;else raise;end if;end;
  if not rejected then raise exception 'manual crown bypass';end if;
  for i in 1..n loop
   perform set_config('king.test_actor',i::text,false);
   perform public.rewards_king_opening_join(true);
  end loop;
  perform set_config('king.test_actor','1',false);
  perform public.rewards_king_opening_join(true);
  perform public.rewards_king_opening_join(false);
  perform public.rewards_king_opening_join(true);
  if (select count(*) from rewards.king_opening_entries where cancelled_at is null)<>n then raise exception 'opening registration duplicate';end if;
  if n<32 then
   perform set_config('king.test_actor',(n+1)::text,false);
   rejected:=false;begin perform public.rewards_king_opening_join(true);exception when others then if sqlerrm='king_full' then rejected:=true;else raise;end if;end;
   if not rejected then raise exception 'opening capacity exceeded';end if;
  end if;
  rejected:=false;begin perform public.rewards_king_opening_draw();exception when insufficient_privilege then rejected:=true;end;if not rejected then raise exception 'delegate draw accepted';end if;
  perform set_config('king.test_actor','owner',false);
  rejected:=false;begin perform public.rewards_king_opening_draw();exception when others then if sqlerrm='king_draw_not_ready' then rejected:=true;else raise;end if;end;
  if not rejected then raise exception 'early opening draw';end if;
  perform set_config('king.test_day','2027-01-03',false);
  perform public.rewards_king_opening_draw();
  rejected:=false;begin perform public.rewards_king_opening_draw();exception when others then if sqlerrm='king_draw_already_done' then rejected:=true;else raise;end if;end;
  if not rejected then raise exception 'opening redraw';end if;
  sz:=2;while sz<n loop sz:=sz*2;end loop;
  if (select count(*) from rewards.king_opening_matches)<>sz-1 or (select count(*) from rewards.king_opening_matches where state='bye')<>sz-n then raise exception 'wrong bracket size/byes n=%',n;end if;
  if (select count(distinct x) from (select a x from rewards.king_opening_matches where round_no=1 union all select b from rewards.king_opening_matches where round_no=1) z where x is not null)<>n then raise exception 'missing or duplicated seed n=%',n;end if;
  select array_agg(a order by position) into seeds from rewards.king_opening_matches where round_no=1;
  if seeds is distinct from (select array_agg(x order by x) from unnest(seeds) x) then random_seen:=true;end if;
  first_move:=true;
  loop
   select * into m from rewards.king_opening_matches where state='ready' order by round_no,position limit 1;
   exit when not found;
   if first_move then
    rejected:=false;begin perform public.rewards_king_opening_result(m.id,5,5,m.revision,null);exception when others then if sqlerrm='king_invalid_score' then rejected:=true;else raise;end if;end;
    if not rejected then raise exception 'invalid opening score accepted';end if;
   end if;
   perform public.rewards_king_opening_result(m.id,5+(m.position%3),2,m.revision,null);
   if first_move and m.round_no<(select rounds from rewards.king_opening) then
    original:=m.a;
    rejected:=false;begin perform public.rewards_king_opening_result(m.id,3,7,m.revision,'stale');exception when others then if sqlerrm='king_stale_match' then rejected:=true;else raise;end if;end;
    if not rejected then raise exception 'stale opening result accepted';end if;
    perform public.rewards_king_opening_result(m.id,3,7,m.revision+1,'Fixture correction before next result');
    select * into strict parent from rewards.king_opening_matches where round_no=m.round_no+1 and position=(m.position+1)/2;
    if (case when m.position%2=1 then parent.a else parent.b end) is distinct from m.b then raise exception 'correction did not advance new winner';end if;
   end if;
   first_move:=false;
  end loop;
  select winner_id into final_winner from rewards.king_opening;
  if (select status from rewards.king_opening)<>'complete' or (select count(*) from rewards.king_opening_matches where state='played')<>n-1 or (select count(*) from rewards.king_reigns where ended_at is null)<>1 or not (select enabled from rewards.king_settings) then raise exception 'automatic final failed n=%',n;end if;
  if (select player_id from rewards.king_reigns where ended_at is null) is distinct from final_winner then raise exception 'wrong first king';end if;
  if exists(select 1 from rewards.king_reward_payments) or exists(select 1 from rewards.test_ledger) then raise exception 'automatic payout';end if;
 end loop;
 if not random_seen then raise exception 'all opening seeds sorted';end if;
end$$;
select 'KING_R08_ALL_BRACKETS_2_TO_32_PASS' as result;
DO $$
declare first_crown uuid; active_player uuid; q record; v record; next_id uuid; r jsonb; blocked boolean; i int:=0; next_king uuid;
begin
 perform set_config('king.test_actor','owner',false);
 select id,player_id into first_crown,active_player from rewards.king_reigns where ended_at is null;
 for v in select id from rewards.players where id<>active_player order by id limit 5 loop
  perform set_config('king.test_actor',right(v.id::text,2)::int::text,false);
  perform public.rewards_king_join('2027-01-04');
 end loop;
 perform set_config('king.test_actor','owner',false);
 blocked:=false;begin perform public.rewards_king_daily_draw('2027-01-04');exception when others then if sqlerrm='king_draw_not_ready' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'early daily draw';end if;
 perform set_config('king.test_day','2027-01-04',false);
 if public.rewards_king_state(true)->'next'<>'null'::jsonb then raise exception 'undrawn queue exposed as next';end if;
 select id into next_id from rewards.king_requests where state='queued' order by position limit 1;
 blocked:=false;begin perform public.rewards_king_resolve(next_id,first_crown,'challenger','3-5',null);exception when others then if sqlerrm='king_draw_required' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'undrawn queue result accepted';end if;
 perform public.rewards_king_daily_draw('2027-01-04');
 if (select array_agg(position order by position) from rewards.king_requests where day='2027-01-04' and state='queued')<>array[1,2,3,4,5] then raise exception 'daily draw positions wrong';end if;
 blocked:=false;begin perform public.rewards_king_daily_draw('2027-01-04');exception when others then if sqlerrm='king_draw_already_done' then blocked:=true;else raise;end if;end;
 if not blocked then raise exception 'daily redraw accepted';end if;
 for q in select id,challenger_id,position from rewards.king_requests where day='2027-01-04' and state='queued' order by position loop
  r:=public.rewards_king_state(true);
  if r->'next'->>'id'<>q.id::text then raise exception 'daily queue wrong';end if;
  next_king:=(r->'king'->>'id')::uuid;
  perform public.rewards_king_resolve(q.id,next_king,'challenger','3-7',null);
  if (select player_id from rewards.king_reigns where ended_at is null)<>q.challenger_id then raise exception 'daily transfer wrong';end if;
  i:=i+1;
 end loop;
 if i<>5 or (select count(*) from rewards.king_reigns)<>6 then raise exception 'daily progression failed';end if;
 if exists(select 1 from rewards.king_reward_payments) or exists(select 1 from rewards.test_ledger) then raise exception 'automatic payout';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'rewards_king_%' and (has_function_privilege('anon',p.oid,'execute') or has_function_privilege('service_role',p.oid,'execute'))) then raise exception 'unsafe RPC';end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='rewards' and c.relname like 'king_%' and c.relkind='r' and (not c.relrowsecurity or has_table_privilege('authenticated',c.oid,'select') or has_table_privilege('service_role',c.oid,'insert'))) then raise exception 'unsafe table';end if;
end$$;
select 'KING_R08_RANDOM_DAILY_CHAIN_PASS' as result;

-- R11: dedicated operator access and public projection. New synthetic contest.
create function rewards.current_actor() returns uuid language sql stable as $$ select case when current_setting('king.test_actor')='owner' then '00000000-0000-0000-0000-000000000099'::uuid else rewards.cm154_require_member() end $$;
\ir ../supabase/migrations/20270102120000_king_home_result_operators.sql
truncate rewards.king_opening_matches,rewards.king_opening_entries,rewards.king_daily_draws,rewards.king_requests,rewards.king_reigns,rewards.king_reward_payments;
update rewards.king_opening set status='draft',match_day=null,rounds=null,drawn_at=null,drawn_by=null,winner_id=null,capacity=6;
update rewards.king_settings set enabled=false,daily_capacity=5,rules='',win_min=5,win_max=7;
update rewards.king_reward_policy set approved_at=null,approved_by=null,payments_enabled=false;
begin;
set local role anon;
do $$begin if public.plato_king_public_summary() is not null then raise exception 'draft leaked';end if;end$$;
rollback;
do $$
declare m rewards.king_opening_matches%rowtype; q rewards.king_requests%rowtype; k rewards.king_reigns%rowtype; gid uuid; n int; blocked bool; first_result uuid; first_revision integer; pub jsonb;
begin
 perform set_config('king.test_actor','owner',false);
 perform set_config('king.test_day','2027-01-02',false);
 perform public.rewards_king_opening_config('2027-01-03',6,'Fixture match rules',true);
 perform public.rewards_king_reward_config(20,10,10,25,50,100,true);
 if not public.rewards_king_results_grant('P32') then raise exception 'grant not created';end if;
 if public.rewards_king_results_grant('P32') then raise exception 'duplicate grant';end if;
 gid:=(public.rewards_king_results_grants()->0->>'id')::uuid;
 for n in 1..6 loop perform set_config('king.test_actor',n::text,false);perform public.rewards_king_opening_join(true);end loop;
 pub:=public.plato_king_public_summary();
 if (pub->>'opening_count')::int<>6 or not(pub->>'can_join')::bool or pub ? 'entries' or pub ? 'matches' or pub ? 'rules' then raise exception 'public projection incorrect';end if;
 perform set_config('king.test_actor','31',false);
 if public.rewards_king_results_access() then raise exception 'ungranted access';end if;
 blocked:=false;begin perform public.rewards_king_opening_state(true);exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'ungranted read';end if;
 perform set_config('king.test_actor','32',false);
 if not public.rewards_king_results_access() or jsonb_array_length(public.rewards_king_opening_state(true)->'entries')<>6 then raise exception 'delegate roster';end if;
 blocked:=false;begin perform public.rewards_king_results_grant('P31');exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'delegate grant';end if;
 blocked:=false;begin perform public.rewards_king_opening_draw();exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'delegate draw';end if;
 blocked:=false;begin perform public.rewards_king_reward_config(1,1,1,1,1,1,true);exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'delegate reward config';end if;
 perform set_config('king.test_actor','owner',false);perform set_config('king.test_day','2027-01-03',false);perform public.rewards_king_opening_draw();
 perform set_config('king.test_actor','32',false);
 select * into m from rewards.king_opening_matches where state='ready' order by round_no,position limit 1;
 first_result:=m.id;first_revision:=m.revision;
 perform public.rewards_king_opening_result(m.id,6,2,m.revision,null);
 blocked:=false;begin perform public.rewards_king_opening_result(first_result,2,7,first_revision+1,'correction');exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'delegate correction';end if;
 loop select * into m from rewards.king_opening_matches where state='ready' order by round_no,position limit 1;exit when not found;perform public.rewards_king_opening_result(m.id,5,2,m.revision,null);end loop;
 if (select status from rewards.king_opening)<>'complete' or (select count(*) from rewards.king_opening_matches where state='played')<>5 then raise exception 'delegate progression';end if;
 select * into k from rewards.king_reigns where ended_at is null;
 if not exists(select 1 from rewards.audit_logs where actor_id='00000000-0000-0000-0000-000000000032' and action='king.opening_result') then raise exception 'delegate audit missing';end if;
 perform set_config('king.test_actor','30',false);perform public.rewards_king_join('2027-01-04');
 perform set_config('king.test_actor','29',false);perform public.rewards_king_join('2027-01-04');
 perform set_config('king.test_actor','owner',false);perform set_config('king.test_day','2027-01-04',false);perform public.rewards_king_daily_draw('2027-01-04');
 select * into q from rewards.king_requests where state='queued' order by position limit 1;
 perform set_config('king.test_actor','32',false);
 blocked:=false;begin perform public.rewards_king_resolve(q.id,k.id,'void',null,'not allowed');exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'delegate void';end if;
 perform public.rewards_king_resolve(q.id,k.id,'challenger','3-7',null);
 if (select player_id from rewards.king_reigns where ended_at is null)<>q.challenger_id then raise exception 'delegate daily transfer';end if;
 perform set_config('king.test_actor','owner',false);perform public.rewards_king_results_revoke(gid);
 perform set_config('king.test_actor','32',false);
 if public.rewards_king_results_access() then raise exception 'revocation ineffective';end if;
 blocked:=false;begin perform public.rewards_king_state(true);exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'revoked roster';end if;
 select * into k from rewards.king_reigns where ended_at is null;
 select * into q from rewards.king_requests where state='queued' order by position limit 1;
 blocked:=false;begin perform public.rewards_king_resolve(q.id,k.id,'defender','5-3',null);exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'revoked result';end if;
 if has_function_privilege('anon','public.rewards_king_results_grant(text)','execute') or has_function_privilege('service_role','public.rewards_king_results_access()','execute') or has_table_privilege('authenticated','rewards.king_result_operators','select') then raise exception 'unsafe operator ACL';end if;
end$$;
select 'KING_R11_OPERATOR_AND_PUBLIC_SUMMARY_PASS' as result;

\ir ../supabase/migrations/20270102130000_king_home_visibility.sql
do $$
declare before_state jsonb; after_state jsonb; blocked boolean; shown boolean;
begin
 perform set_config('king.test_actor','owner',false);
 before_state:=public.rewards_king_opening_state(true);
 if not public.rewards_king_home_visibility() or public.plato_king_public_summary() is null then raise exception 'default crown home hidden';end if;
 shown:=public.rewards_king_set_home_visibility(false);
 if shown or public.plato_king_public_summary() is not null then raise exception 'hide failed';end if;
 after_state:=public.rewards_king_opening_state(true);
 if before_state<>after_state then raise exception 'visibility changed opening';end if;
 perform set_config('king.test_actor','32',false);
 blocked:=false;begin perform public.rewards_king_set_home_visibility(true);exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'nonowner visibility mutation';end if;
 blocked:=false;begin perform public.rewards_king_home_visibility();exception when insufficient_privilege then blocked:=true;end;if not blocked then raise exception 'nonowner visibility read';end if;
 perform set_config('king.test_actor','owner',false);
 shown:=public.rewards_king_set_home_visibility(true);
 if not shown or public.plato_king_public_summary() is null then raise exception 'show failed';end if;
 if has_function_privilege('anon','public.rewards_king_set_home_visibility(boolean)','execute') or has_function_privilege('service_role','public.rewards_king_home_visibility()','execute') then raise exception 'unsafe visibility ACL';end if;
end$$;
select 'KING_R12_HOME_VISIBILITY_PASS' as result;
