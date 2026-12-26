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
\ir ../supabase/migrations/20261226070000_cm149_prediction_window.sql
-- Actual production migration and original column-specific privileges.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
set local role p08_ir_service;
insert into private.p07_question(tournament_id,title,closes_at,spec,opens_at) values('00000000-0000-0000-0000-000000000002','schedule',clock_timestamp()+interval '2 hours','{"kind":"custom","options":[{"id":"1","label":"A"},{"id":"2","label":"B"}]}',clock_timestamp()+interval '1 hour');
update private.p07_question set opens_at=clock_timestamp()+interval '30 minutes', closes_at=clock_timestamp()+interval '1 hour' where title='schedule';
do $$begin if not exists(select from private.p07_question where title='schedule' and status='draft' and opens_at>clock_timestamp()) then raise exception 'draft save did not persist';end if;end$$;
update private.p07_question set status='published' where title='schedule';
do $$begin
 if private.p08_prediction_open((select id from private.p07_question where title='schedule')) then raise exception 'early response accepted';end if;
 begin
  update private.p07_question set opens_at=null where title='schedule';
  raise exception 'published window changed' using errcode='P9999';
 exception when raise_exception then null;end;
 begin
  update private.p07_question set status='draft' where title='schedule';
  raise exception 'published question reverted' using errcode='P9999';
 exception when raise_exception then null;end;
end$$;
reset role;
-- Create a second historical/immediate draft using the existing INSERT contract.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
set local role p08_ir_service;
insert into private.p07_question(tournament_id,title,closes_at,spec) values('00000000-0000-0000-0000-000000000002','immediate',clock_timestamp()+interval '1 hour','{"kind":"custom"}');
update private.p07_question set status='published' where title='immediate';
do $$begin if not private.p08_prediction_open((select id from private.p07_question where title='immediate')) then raise exception 'legacy immediate question blocked';end if;end$$;
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
set local role p08_ir_service;
do $$begin
 if private.p08_prediction_open((select id from private.p07_question where title='schedule')) then raise exception 'early player response accepted';end if;
 begin
  insert into private.p07_question(tournament_id,title,closes_at,spec,opens_at) values('00000000-0000-0000-0000-000000000002','unauthorized',now()+interval '1 hour','{"kind":"custom"}',null);
  raise exception 'non-owner insert permitted' using errcode='P9999';
 exception when insufficient_privilege then null;end;
end$$;
reset role;
rollback;
