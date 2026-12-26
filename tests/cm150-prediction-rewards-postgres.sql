\set ON_ERROR_STOP on
begin;
create role p08_ir_service nologin;
create role anon nologin;
create role authenticated nologin;
create schema private;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function private.has_role(text[]) returns boolean language sql stable as $$select auth.uid()='00000000-0000-0000-0000-000000000001'::uuid$$;
create function private.p08_prediction_visible(uuid) returns boolean language sql stable as $$select true$$;
create table private.p07_question(id uuid primary key default gen_random_uuid(),tournament_id uuid not null,title text not null,status text default 'draft' check(status in('draft','published','closed')),closes_at timestamptz not null,spec jsonb not null);
alter table private.p07_question enable row level security;
create policy p08_p07_question_read on private.p07_question for select to p08_ir_service using(status<>'draft' or private.has_role(array['owner']));
create policy p08_p07_question_insert on private.p07_question for insert to p08_ir_service with check(private.has_role(array['owner']) and status='draft' and closes_at>clock_timestamp() and private.p08_prediction_visible(tournament_id));
create policy p08_p07_question_update on private.p07_question for update to p08_ir_service using(private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id)) with check(private.has_role(array['owner']) and private.p08_prediction_visible(tournament_id) and status in('published','closed'));
grant usage on schema private,auth to p08_ir_service;
grant select(id,tournament_id,title,status,closes_at,spec),insert(tournament_id,title,closes_at,spec),update(status) on private.p07_question to p08_ir_service;
create function private.p08_prediction_event(uuid) returns table(id uuid,status text) language sql as $$select $1,'ongoing'::text$$;
create function private.p08_prediction_open(uuid) returns boolean language sql security definer set search_path='' as $$select false$$;
create table private.p07_answer(question_id uuid,user_id uuid,answer jsonb,primary key(question_id,user_id));
create table private.p07_custom_key(question_id uuid,revision integer,answer text,primary key(question_id,revision));
create table public.profiles(id uuid primary key,display_name text,plato_id text);
\ir ../supabase/migrations/20261226090000_cm150_prediction_rewards.sql

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
set local role p08_ir_service;
insert into private.p07_prediction_rewards(tournament_id,settings,revision,updated_by)
values ('00000000-0000-0000-0000-000000000002','{"points":{"winner":2,"score":5,"champion":10,"custom":1},"overrides":[{"matchKey":"group|m1","winner":3,"score":7}],"prizes":[{"rank":1,"amount":5000,"unit":"items"}],"minCorrectPercent":50,"tiePolicy":"hold","conditions":"","showLeaderboard":false}',1,auth.uid()),
('00000000-0000-0000-0000-000000000009','{"points":{"winner":10,"score":20,"champion":30,"custom":1},"overrides":[],"prizes":[],"minCorrectPercent":0,"tiePolicy":"shared","conditions":"","showLeaderboard":true}',1,auth.uid());
update private.p07_prediction_rewards set revision=2,updated_by=auth.uid(),settings=jsonb_set(settings,'{conditions}','"saved"') where tournament_id='00000000-0000-0000-0000-000000000002';
do $$begin if (select count(*) from private.p07_prediction_rewards where revision=1)<>1 then raise exception 'event isolation';end if;end$$;
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
set local role p08_ir_service;
do $$begin
 if exists(select from private.p07_prediction_rewards) then raise exception 'draft leaked';end if;
 begin
  insert into private.p07_prediction_rewards(tournament_id,settings,revision,updated_by) values('00000000-0000-0000-0000-000000000008','{}',1,auth.uid());
  raise exception 'unauthorized insert' using errcode='P9999';
 exception when insufficient_privilege then null;end;
end$$;
reset role;
insert into public.profiles values ('00000000-0000-0000-0000-000000000003','Alpha','alpha'),('00000000-0000-0000-0000-000000000004','Beta','beta'),('00000000-0000-0000-0000-000000000005','Gamma','gamma');
insert into private.p07_question(id,tournament_id,title,status,closes_at,spec) values
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000002','winner','closed',now()-interval '1 hour','{"kind":"winner","phase":"group","matchId":"m1"}'),
('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000002','score','closed',now()-interval '1 hour','{"kind":"score","phase":"group","matchId":"m1"}'),
('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000002','custom','closed',now()-interval '1 hour','{"kind":"custom"}'),
('00000000-0000-0000-0000-000000000014','00000000-0000-0000-0000-000000000002','open','published',now()+interval '1 hour','{"kind":"champion"}'),
('00000000-0000-0000-0000-000000000015','00000000-0000-0000-0000-000000000009','other','closed',now()-interval '1 hour','{"kind":"winner","phase":"group","matchId":"m1"}');
insert into private.p07_custom_key values ('00000000-0000-0000-0000-000000000013',1,'x');
insert into private.p07_answer values
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000003','"A"'),
('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000003','[3,1]'),
('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000003','"x"'),
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000004','"A"'),
('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000004','[3,1]'),
('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000004','"x"'),
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000005','"A"'),
('00000000-0000-0000-0000-000000000014','00000000-0000-0000-0000-000000000005','"A"'),
('00000000-0000-0000-0000-000000000015','00000000-0000-0000-0000-000000000005','"A"');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
set local role p08_ir_service;
do $$declare j jsonb;begin
 j:=private.p07_prediction_standings('00000000-0000-0000-0000-000000000002','{"00000000-0000-0000-0000-000000000011":"A","00000000-0000-0000-0000-000000000012":[3,1],"00000000-0000-0000-0000-000000000014":"A","00000000-0000-0000-0000-000000000015":"A"}');
 if j->>'resolved'<>'3' or j->>'total'<>'4' or jsonb_array_length(j->'rows')<>3 or j->'rows'->0->>'points'<>'11' or j->'rows'->1->>'rank'<>'1' or j->'rows'->0->>'tied'<>'true' or j->'rows'->2->>'eligible'<>'false' then raise exception 'ranking failed %',j;end if;
 begin
 update private.p07_prediction_rewards set revision=3,updated_by=auth.uid() where tournament_id='00000000-0000-0000-0000-000000000002';
 raise exception 'published settings changed' using errcode='P9999';
 exception when raise_exception then null;end;
end$$;
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
set local role p08_ir_service;
do $$declare j jsonb;begin
 j:=private.p07_prediction_standings('00000000-0000-0000-0000-000000000002','{"00000000-0000-0000-0000-000000000011":"A"}');
 if jsonb_array_length(j->'rows')<>1 or j->'rows'->0->>'platoId'<>'alpha' or j->'rows'->0->>'mine'<>'true' then raise exception 'private rankings leaked %',j;end if;
end$$;
reset role;
do $$begin
 if has_table_privilege('authenticated','private.p07_prediction_rewards','select') or has_function_privilege('authenticated','private.p07_prediction_standings(uuid,jsonb)','execute') or has_function_privilege('anon','private.p07_prediction_standings(uuid,jsonb)','execute') then raise exception 'unexpected public grant';end if;
end$$;
rollback;
