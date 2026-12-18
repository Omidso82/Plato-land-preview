-- Only for a fresh synthetic CI database. Emulates the managed Auth grant boundary.
\set ON_ERROR_STOP on
do $$ begin
  if current_database() <> 'plato_p08_cm34' then raise exception 'wrong fixture'; end if;
  if not exists(select from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select from pg_roles where rolname='service_role') then create role service_role nologin; end if;
  if not exists(select from pg_roles where rolname='p08_ir_service') then create role p08_ir_service nologin noinherit; end if;
  if not exists(select from pg_roles where rolname='p08_match_writer') then create role p08_match_writer nologin noinherit; end if;
end $$;
create role cm34_platform_owner nologin noinherit;
create role cm34_migration_owner nologin noinherit;
create role cm34_legacy nologin noinherit;
create schema auth authorization cm34_platform_owner;
create schema private authorization cm34_migration_owner;
grant usage,create on schema public to cm34_migration_owner;
set role cm34_platform_owner;
CREATE OR REPLACE FUNCTION auth.uid()
 RETURNS uuid
 LANGUAGE sql
 STABLE
AS $function$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$function$
;
grant execute on function auth.uid() to public;
grant usage on schema auth to cm34_migration_owner,cm34_legacy;
reset role;
set role cm34_migration_owner;
create table public.tournaments(id uuid primary key,status text);
create table public.audit_logs(actor_id uuid,action text,entity_type text,entity_id text,details jsonb,created_at timestamptz);
CREATE OR REPLACE FUNCTION public.capture_audit_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_new jsonb;
  v_old jsonb;
  v_row jsonb;
  v_entity_id text;
  v_tournament_id text;
  v_actor uuid := auth.uid();
begin
  if tg_op = 'INSERT' then
    v_new := to_jsonb(new);
    v_row := v_new;
  elsif tg_op = 'UPDATE' then
    v_new := to_jsonb(new);
    v_old := to_jsonb(old);
    v_row := v_new;
  else
    v_old := to_jsonb(old);
    v_row := v_old;
  end if;

  v_entity_id := coalesce(v_row->>'id', v_row->>'slug');
  if v_entity_id is null and v_row ? 'player_id' then
    v_entity_id := coalesce(v_row->>'tournament_id','') || ':' || coalesce(v_row->>'player_id','');
  end if;
  v_tournament_id := coalesce(v_new->>'tournament_id', v_old->>'tournament_id');
  if tg_table_name = 'tournaments' then
    v_tournament_id := coalesce(v_new->>'id', v_old->>'id');
  end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, details, created_at)
  values (
    v_actor,
    lower(tg_op),
    tg_table_name,
    v_entity_id,
    jsonb_strip_nulls(jsonb_build_object(
      'tournament_id', v_tournament_id,
      'status_before', v_old->>'status',
      'status_after', v_new->>'status'
    )),
    now()
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$function$
;
revoke all on function public.capture_audit_event() from public;
grant execute on function public.capture_audit_event() to service_role;
create trigger fixture_audit after insert or update on public.tournaments for each row execute function public.capture_audit_event();
alter table public.tournaments enable row level security;
alter table public.audit_logs enable row level security;
grant insert on public.tournaments,public.audit_logs to p08_ir_service,p08_match_writer,cm34_legacy;
grant usage on schema private to p08_ir_service,p08_match_writer;
create policy fixture_event on public.tournaments for insert to p08_ir_service,p08_match_writer,cm34_legacy
 with check (auth.uid() is not null and status='draft');
create policy fixture_audit_insert on public.audit_logs for insert to p08_ir_service,p08_match_writer,cm34_legacy
 with check (pg_trigger_depth()>0 and actor_id=auth.uid());
create temp table cm34_before on commit preserve rows as
 select pg_get_functiondef(oid) body,proowner,proacl from pg_proc where oid='public.capture_audit_event()'::regprocedure;
do $$ begin
  if has_schema_privilege(current_user,'auth','USAGE WITH GRANT OPTION') or has_function_privilege(current_user,'auth.uid()','EXECUTE WITH GRANT OPTION') then
    raise exception 'fixture migration role is too privileged';
  end if;
end $$;
\ir ../ops/universal-tournament/p08/CM34-AUTH-COMPAT-CANDIDATE.sql
grant execute on function private.p08_runtime_uid() to p08_ir_service,p08_match_writer;
do $$ begin
  if exists(select from pg_proc p,cm34_before b where p.oid='public.capture_audit_event()'::regprocedure and (p.proowner is distinct from b.proowner or p.proacl is distinct from b.proacl or p.prosecdef)) then raise exception 'audit security metadata changed'; end if;
  if has_schema_privilege('p08_ir_service','auth','USAGE') or has_schema_privilege('p08_match_writer','auth','USAGE') or has_function_privilege('cm34_legacy','private.p08_runtime_uid()','EXECUTE') then raise exception 'unexpected access'; end if;
  if exists(select from pg_proc where oid='private.p08_runtime_uid()'::regprocedure and (prosecdef or prosqlbody is null)) then raise exception 'bridge is not prebound invoker'; end if;
end $$;
reset role;

set role p08_ir_service;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000034',false);
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000099"}',false);
do $$ begin
  if private.p08_runtime_uid() is distinct from '00000000-0000-0000-0000-000000000034'::uuid then raise exception 'sub precedence failed'; end if;
  begin perform auth.uid(); raise exception 'direct auth schema access allowed'; exception when insufficient_privilege then null; end;
  begin insert into public.audit_logs(actor_id) values(private.p08_runtime_uid()); raise exception 'direct audit insert allowed'; exception when insufficient_privilege then null; end;
end $$;
insert into public.tournaments values('00000000-0000-0000-0000-000000000001','draft');
select set_config('request.jwt.claim.sub','',false);
do $$ begin if private.p08_runtime_uid() is distinct from '00000000-0000-0000-0000-000000000099'::uuid then raise exception 'claims fallback failed'; end if; end $$;
select set_config('request.jwt.claims','',false);
do $$ begin
  if private.p08_runtime_uid() is not null then raise exception 'missing identity not null'; end if;
  begin insert into public.tournaments values('00000000-0000-0000-0000-000000000004','draft'); raise exception 'missing identity admitted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set role p08_match_writer;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000035',false);
insert into public.tournaments values('00000000-0000-0000-0000-000000000002','draft');
reset role;
set role cm34_legacy;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000036',false);
insert into public.tournaments values('00000000-0000-0000-0000-000000000003','draft');
reset role;
do $$ begin
  if (select count(*) from public.audit_logs)<>3 or exists(
    select 1 from (values
     ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000034'::uuid),
     ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000035'::uuid),
     ('00000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000036'::uuid)) e(entity,actor)
    where not exists(select from public.audit_logs a where a.entity_id=e.entity and a.actor_id=e.actor and a.action='insert' and a.entity_type='tournaments' and a.details->>'status_after'='draft')
  ) then raise exception 'audit actor or legacy path mismatch'; end if;
end $$;

-- Restore original audit definition and remove the bridge; no CASCADE.
set role cm34_migration_owner;
do $$ declare original text; begin select body into original from cm34_before; execute original; end $$;
drop function private.p08_runtime_uid() restrict;
do $$ begin
  if exists(select from pg_proc p,cm34_before b where p.oid='public.capture_audit_event()'::regprocedure and (pg_get_functiondef(p.oid) is distinct from b.body or p.proowner is distinct from b.proowner or p.proacl is distinct from b.proacl)) then raise exception 'legacy audit restore mismatch'; end if;
end $$;
reset role;
\echo CM34_MANAGED_AUTH_BOUNDARY_PASS
