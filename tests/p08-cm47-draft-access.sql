\set ON_ERROR_STOP on
begin;
create role p08_ir_service nologin noinherit nosuperuser nocreatedb nocreaterole nobypassrls;
create table public.tournaments(id integer primary key,title text,status text,registration_open boolean,
 description text,rules text,prize_details jsonb,registration_starts_at timestamptz,registration_ends_at timestamptz,starts_at timestamptz,
 platform_settings jsonb,other_private text);
alter table public.tournaments enable row level security;
grant select(id,title,status,registration_open,platform_settings),insert(id,title,status,registration_open,platform_settings),
 update(status,registration_open,platform_settings) on public.tournaments to p08_ir_service;
-- Model the existing core role policies: scoped managed rows, owner-only persistence.
create policy fixture_core_read on public.tournaments for select to p08_ir_service using(id=1);
create policy fixture_core_insert on public.tournaments for insert to p08_ir_service
 with check(id=1 and current_setting('fixture.owner',true)='yes' and status='draft' and not registration_open);
create policy fixture_core_update on public.tournaments for update to p08_ir_service
 using(id=1) with check(id=1 and current_setting('fixture.owner',true)='yes');
insert into public.tournaments(id,title,status,registration_open,other_private) values(2,'legacy','published',true,'private');
-- The runner removes only the candidate's BEGIN/COMMIT and inserts the exact grants here.
\i /tmp/p08-cm47-grants.sql
set local role p08_ir_service;
select set_config('fixture.owner','yes',true);
insert into public.tournaments(id,title,status,registration_open,description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at,platform_settings)
 values(1,'draft','draft',false,'description','rules','{"text":"prize"}','2026-12-24','2026-12-25','2026-12-26','{}');
update public.tournaments set title='edited',description='changed',rules='new',prize_details='{"text":"new"}',
 registration_starts_at='2026-12-25',registration_ends_at='2026-12-26',starts_at='2026-12-27',
 platform_settings=jsonb_set(platform_settings,'{require_profile_screenshot}','true')
 where id=1 and status='draft' and not registration_open;
do $$ begin
 if not exists(select from public.tournaments where id=1 and title='edited' and description='changed' and rules='new'
  and prize_details->>'text'='new' and registration_starts_at='2026-12-25' and registration_ends_at='2026-12-26'
  and starts_at='2026-12-27' and platform_settings->>'require_profile_screenshot'='true') then raise exception 'metadata write mismatch'; end if;
 if exists(select from public.tournaments where id=2) then raise exception 'legacy leaked'; end if;
 if has_column_privilege(current_user,'public.tournaments','other_private','SELECT') or
    has_column_privilege(current_user,'public.tournaments','other_private','UPDATE') or
    has_table_privilege(current_user,'public.tournaments','DELETE') then raise exception 'overbroad grant'; end if;
end $$;
select set_config('fixture.owner','no',true);
do $$ begin
 begin
  update public.tournaments set description='unauthorized' where id=1;
  raise exception 'non-owner write accepted';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role;
rollback;
do $$ begin
 if to_regclass('public.tournaments') is not null or exists(select from pg_roles where rolname='p08_ir_service')
 then raise exception 'test transaction did not roll back'; end if;
end $$;
