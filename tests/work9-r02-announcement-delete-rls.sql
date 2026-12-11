\set ON_ERROR_STOP on
create schema if not exists auth;
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $$;
create table public.work9_test_roles(user_id uuid primary key, role text not null);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create or replace function public.current_user_role() returns text language sql stable security definer set search_path=public,pg_temp as $$
  select role from public.work9_test_roles where user_id=auth.uid()
$$;
create table public.plato_temp_upcoming_announcements(id uuid primary key, title text not null, visible boolean not null default true, created_at timestamptz not null default now());
alter table public.plato_temp_upcoming_announcements enable row level security;
grant select on public.plato_temp_upcoming_announcements to anon;
grant select,insert,update on public.plato_temp_upcoming_announcements to authenticated;
create policy upcoming_public_read on public.plato_temp_upcoming_announcements for select to anon,authenticated using (visible);
create policy upcoming_owner_read on public.plato_temp_upcoming_announcements for select to authenticated using ((select public.current_user_role())='owner');
create policy upcoming_owner_insert on public.plato_temp_upcoming_announcements for insert to authenticated with check ((select public.current_user_role())='owner');
create policy upcoming_owner_update on public.plato_temp_upcoming_announcements for update to authenticated using ((select public.current_user_role())='owner') with check ((select public.current_user_role())='owner');
\ir ../supabase/migrations/20261211193840_work9_r02_owner_delete_upcoming_announcements.sql
insert into public.work9_test_roles values
  ('11111111-1111-4111-8111-111111111111','player'),
  ('22222222-2222-4222-8222-222222222222','owner');
insert into public.plato_temp_upcoming_announcements(id,title) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','Ordinary user cannot delete'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','Owner can delete');
do $$ begin
  if has_table_privilege('anon','public.plato_temp_upcoming_announcements','DELETE') then
    raise exception 'anonymous role unexpectedly has DELETE privilege';
  end if;
  if not has_table_privilege('authenticated','public.plato_temp_upcoming_announcements','DELETE') then
    raise exception 'authenticated role lacks DELETE privilege required by owner policy';
  end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
delete from public.plato_temp_upcoming_announcements where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
reset role;
do $$ begin
  if not exists(select 1 from public.plato_temp_upcoming_announcements where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
    raise exception 'ordinary user deleted an owner announcement';
  end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
delete from public.plato_temp_upcoming_announcements where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
reset role;
do $$ begin
  if exists(select 1 from public.plato_temp_upcoming_announcements where id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb') then
    raise exception 'owner DELETE policy failed';
  end if;
end $$;
drop policy upcoming_owner_delete on public.plato_temp_upcoming_announcements;
revoke delete on public.plato_temp_upcoming_announcements from authenticated;
do $$ begin
  if has_table_privilege('authenticated','public.plato_temp_upcoming_announcements','DELETE') then
    raise exception 'migration rollback left authenticated DELETE privilege enabled';
  end if;
end $$;
drop table public.plato_temp_upcoming_announcements;
drop table public.work9_test_roles;
drop function public.current_user_role();
drop function auth.uid();
