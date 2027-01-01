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
create function private.cm113_assert_owner() returns uuid language plpgsql as $begin if current_setting('king.test_actor')<>'owner' then raise exception 'Owner required' using errcode='42501';end if;perform 1 from rewards.fixture_owner_permission where id=1 for share;return '00000000-0000-0000-0000-000000000099';end$;
insert into rewards.players select ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,8) i;
create function rewards.cm154_members() returns table(member_id uuid,display_name text,plato_id text) language sql stable as $$ select id,'Player '||right(id::text,2),'P'||right(id::text,2) from rewards.players $$;
create function rewards.cm154_require_member() returns uuid language sql stable as $$ select ('00000000-0000-0000-0000-'||lpad(current_setting('king.test_actor'),12,'0'))::uuid $$;
create function private.cm113_manual_target(p_plato text) returns table(player_id uuid,display_name text,normalized_id text) language sql as $$select member_id,display_name,plato_id from rewards.cm154_members() where plato_id=p_plato$$;
create table rewards.activity_events(id uuid primary key default gen_random_uuid(),player_id uuid,event_type text,event_key text unique,occurred_at timestamptz,activity_date date,source_ref text,status text);
create table rewards.cm113_event_details(event_id uuid primary key,player_id uuid,public_title text,public_note text);
create table rewards.test_ledger(id uuid primary key default gen_random_uuid(),player_id uuid,operation_key text unique,points bigint);
create function rewards.post_delta(p_player uuid,p_key text,p_earned bigint,p_available bigint,p_reserved bigint,p_spent bigint,p_reason text,p_actor uuid,p_event uuid,p_version uuid) returns uuid language sql as $$insert into rewards.test_ledger(player_id,operation_key,points) values(p_player,p_key,p_earned) returning id$$;
\ir ../supabase/migrations/20270101150000_king_crown.sql
-- Reproduce the production PostgREST STABLE transaction lock error before fixing it.
begin read only;
do $
declare rejected integer:=0;
begin
 perform set_config('king.test_actor','owner',true);
 perform set_config('king.test_day','2027-01-02',true);
 begin perform public.rewards_king_state(true); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 begin perform public.rewards_king_rewards_state(); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 begin perform public.rewards_king_period('2027-01-01','2027-01-02'); exception when read_only_sql_transaction then rejected:=rejected+1;end;
 if rejected<>3 then raise exception 'expected three production lock failures, got %',rejected;end if;
end $;
rollback;
select 'KING_OWNER_LOCK_REPRODUCED' as result;
\ir ../supabase/migrations/20270101170000_king_owner_rpc_lock_volatility.sql
-- POST /rpc now receives read-write mode by volatility; only SELECT and ACL locks occur.
begin;
set local role authenticated;
do $
begin
 perform set_config('king.test_actor','owner',true);
 perform set_config('king.test_day','2027-01-02',true);
 if (public.rewards_king_state(true)->>'enabled')::boolean then raise exception 'unexpected activation';end if;
 if (public.rewards_king_rewards_state()->'policy'->>'payments_enabled')::boolean then raise exception 'unexpected payout';end if;
 perform public.rewards_king_period((now() at time zone 'Asia/Tehran')::date-7,(now() at time zone 'Asia/Tehran')::date);
 perform set_config('king.test_actor','2',true);
 begin perform public.rewards_king_state(true); raise exception 'member owner read accepted';exception when insufficient_privilege then null;end;
 begin perform public.rewards_king_rewards_state(); raise exception 'member reward read accepted';exception when insufficient_privilege then null;end;
 begin perform public.rewards_king_period((now() at time zone 'Asia/Tehran')::date-7,(now() at time zone 'Asia/Tehran')::date); raise exception 'member period read accepted';exception when insufficient_privilege then null;end;
 if (public.rewards_king_state(false)->>'enabled')::boolean then raise exception 'member state failed';end if;
end $;
rollback;
do $
begin
 if (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('rewards_king_state','rewards_king_rewards_state','rewards_king_period') and p.provolatile='v')<>3 then raise exception 'wrong RPC volatility';end if;
 if exists(select 1 from rewards.king_reigns) or exists(select 1 from rewards.king_requests) or exists(select 1 from rewards.king_reward_payments) then raise exception 'read caused data changes';end if;
end $;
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
