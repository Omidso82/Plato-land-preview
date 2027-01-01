\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create schema rewards;
create schema private;
create table rewards.players(id uuid primary key);
create table rewards.audit_logs(actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
create function rewards.ac_day() returns date language sql stable as $$ select current_setting('king.test_day')::date $$;
create function rewards.report_mode_is_active() returns boolean language sql stable as $$ select true $$;
create function private.cm113_assert_owner() returns uuid language plpgsql as $$begin if current_setting('king.test_actor')<>'owner' then raise exception 'Owner required' using errcode='42501';end if;return '00000000-0000-0000-0000-000000000099';end$$;
insert into rewards.players select ('00000000-0000-0000-0000-'||lpad(i::text,12,'0'))::uuid from generate_series(1,8) i;
create function rewards.cm154_members() returns table(member_id uuid,display_name text,plato_id text) language sql stable as $$ select id,'Player '||right(id::text,2),'P'||right(id::text,2) from rewards.players $$;
create function rewards.cm154_require_member() returns uuid language sql stable as $$ select ('00000000-0000-0000-0000-'||lpad(current_setting('king.test_actor'),12,'0'))::uuid $$;
create function private.cm113_manual_target(p_plato text) returns table(player_id uuid,display_name text,normalized_id text) language sql as $$select member_id,display_name,plato_id from rewards.cm154_members() where plato_id=p_plato$$;
\ir ../supabase/migrations/20270101150000_king_crown.sql
DO $$
declare state jsonb; old_king uuid; new_king uuid; first_id uuid; second_id uuid; i int; rejected boolean;
begin
 perform set_config('king.test_day','2027-01-02',false);
 perform set_config('king.test_actor','owner',false);
 if (public.rewards_king_state(true)->>'enabled')::boolean then raise exception 'must start off'; end if;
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
select 'KING_CROWN_POSTGRES_PASS' as result;
