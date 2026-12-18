-- Self-contained synthetic PostgreSQL fixture; no real records.
do $$ begin
  if not exists(select from pg_roles where rolname='anon') then create role anon; end if;
  if not exists(select from pg_roles where rolname='authenticated') then create role authenticated; end if;
  if not exists(select from pg_roles where rolname='service_role') then create role service_role; end if;
  if not exists(select from pg_roles where rolname='p08_ir_service') then create role p08_ir_service; end if;
end $$;
create schema private;
create schema auth;
create function public.fi(n int) returns uuid language sql immutable as $$select ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid$$;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('fixture.uid',true),'')::uuid$$;
create function private.has_role(text[]) returns boolean language sql stable as $$select current_setting('fixture.role',true)='owner'$$;
create table auth.users(id uuid primary key);
create table public.tournaments(id uuid primary key, title text, status text, rules text, platform_settings jsonb default '{}', capacity int, registration_open boolean);
create table private.p02_registration_config(tournament_id uuid primary key,rules jsonb);
create table public.registrations(id uuid primary key,tournament_id uuid,player_id uuid,status text,is_reserve boolean);
create table public.profiles(id uuid primary key,plato_id text unique);
create table public.registration_members(registration_id uuid,tournament_id uuid,plato_id text);
create table public.audit_logs(id bigint generated always as identity,actor_id uuid,action text,entity_type text,entity_id text,details jsonb,created_at timestamptz);
create table public.user_notifications(id bigint generated always as identity,user_id uuid references auth.users,tournament_id uuid,notification_type text constraint user_notifications_notification_type_check check(notification_type in ('registration_pending','registration_approved','registration_rejected','reserve_added','reserve_promoted','registration_withdrawn')),title text,body text);
alter table public.audit_logs enable row level security;
alter table public.user_notifications enable row level security;
alter table public.tournaments enable row level security;
create policy fixture_client_insert on public.user_notifications for insert to authenticated with check(true);
grant insert(user_id,tournament_id,notification_type,title,body) on public.user_notifications to authenticated;
grant usage on schema private to p08_ir_service,authenticated,anon;
insert into auth.users select fi(n) from generate_series(90,97) n;
insert into public.tournaments(id,title,status,rules,capacity,registration_open) values(fi(1),'football','published','original',32,true),(fi(2),'other','published','other',16,true),(fi(3),'legacy','published','legacy',16,true),(fi(4),'started','ongoing','started',16,false);
insert into private.p02_registration_config values(fi(1),'{"game":"football","goals":3}'),(fi(2),'{"game":"monster"}'),(fi(4),'{}');
insert into public.registrations values(fi(11),fi(1),fi(91),'approved',false),(fi(12),fi(1),fi(92),'pending',true),(fi(13),fi(1),fi(93),'withdrawn',false),(fi(14),fi(1),fi(94),'rejected',false),(fi(15),fi(2),fi(95),'registered',false);
insert into public.profiles values(fi(96),'Teammate'),(fi(97),'WithdrawnTeammate');
insert into public.registration_members values(fi(11),fi(1),'Teammate'),(fi(13),fi(1),'WithdrawnTeammate'),(fi(11),fi(1),'Teammate');
\ir ../ops/universal-tournament/p08/CM67-PUBLIC-RULES-EDIT-CANDIDATE.sql
do $$ begin
  if has_function_privilege('anon','private.p11_edit_public_rules(uuid,integer,text,text)','execute') or
     has_function_privilege('authenticated','private.p11_edit_public_rules(uuid,integer,text,text)','execute') or
     has_function_privilege('service_role','private.p11_edit_public_rules(uuid,integer,text,text)','execute') or
     has_function_privilege('authenticated','private.p11_read_public_rules(uuid)','execute') then raise exception 'Unintended execute'; end if;
end $$;
set role authenticated;
do $$ begin
  begin insert into public.user_notifications(user_id,tournament_id,notification_type,title,body) values(fi(91),fi(1),'tournament_rules_changed','forged','fake'); raise exception 'forged notice accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set role p08_ir_service;
select set_config('fixture.uid',fi(90)::text,false),set_config('fixture.role','delegate',false);
do $$ begin
  begin perform private.p11_edit_public_rules(fi(1),0,'delegate','bad'); raise exception 'delegate accepted'; exception when insufficient_privilege then null; end;
  begin perform private.p11_read_public_rules(fi(1)); raise exception 'delegate read accepted'; exception when insufficient_privilege then null; end;
end $$;
select set_config('fixture.role','owner',false);
do $$ begin
  if private.p11_read_public_rules(fi(1))->>'revision'<>'0' then raise exception 'initial revision wrong'; end if;
  perform private.p11_edit_public_rules(fi(1),0,'changed','clarified');
  begin perform private.p11_edit_public_rules(fi(1),0,'stale','bad'); raise exception 'stale accepted'; exception when serialization_failure then null; end;
  begin perform private.p11_edit_public_rules(fi(1),1,'changed','no-op'); raise exception 'no-op accepted'; exception when invalid_parameter_value then null; end;
  begin perform private.p11_edit_public_rules(fi(4),0,'after start','bad'); raise exception 'started accepted'; exception when object_not_in_prerequisite_state then null; end;
  begin perform private.p11_edit_public_rules(fi(3),0,'legacy changed','bad'); raise exception 'legacy accepted'; exception when insufficient_privilege then null; end;
  if private.p11_read_public_rules(fi(1))->>'revision'<>'1' or private.p11_read_public_rules(fi(1))->>'text'<>'changed' then raise exception 'readback wrong'; end if;
end $$;
reset role;
do $$ begin
  if (select count(*) from public.user_notifications)<>3 or exists(select from public.user_notifications where user_id not in(fi(91),fi(92),fi(96)) or tournament_id<>fi(1) or notification_type<>'tournament_rules_changed') then raise exception 'recipient isolation failed'; end if;
  if (select count(*) from public.audit_logs where actor_id=fi(90) and action='p11_public_rules_edited' and details->>'before'='original' and details->>'after'='changed' and details->>'reason'='clarified' and details->>'notified'='3')<>1 then raise exception 'history failed'; end if;
  if (select capacity from public.tournaments where id=fi(1))<>32 or not (select registration_open from public.tournaments where id=fi(1)) or (select rules from private.p02_registration_config where tournament_id=fi(1))<>'{"game":"football","goals":3}'::jsonb or (select count(*) from public.registrations)<>5 then raise exception 'tournament data modified'; end if;
end $$;
-- Prove failure to enqueue a notice rolls back both text and audit.
alter table public.user_notifications add constraint fixture_reject_notice check(body not like '%force failure%');
set role p08_ir_service;
do $$ begin
  begin perform private.p11_edit_public_rules(fi(1),1,'uncommitted','force failure'); raise exception 'notification failure accepted'; exception when check_violation then null; end;
  if private.p11_read_public_rules(fi(1))->>'text'<>'changed' or private.p11_read_public_rules(fi(1))->>'revision'<>'1' then raise exception 'atomic rollback failed'; end if;
end $$;
reset role;
\ir ../ops/universal-tournament/p08/CM67-PUBLIC-RULES-EDIT-ROLLBACK.sql
do $$ begin
  if to_regprocedure('private.p11_edit_public_rules(uuid,integer,text,text)') is not null or (select count(*) from public.user_notifications)<>3 or (select count(*) from public.audit_logs)<>1 then raise exception 'rollback lost audit or notices'; end if;
end $$;
\echo CM67_PUBLIC_RULES_SQL_PASS
