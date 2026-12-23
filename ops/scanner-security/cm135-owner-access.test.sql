\set ON_ERROR_STOP on
create role anon;
create schema auth;
create schema private;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create table public.user_roles(user_id uuid,role text);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function private.has_role(text[]) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.user_roles where user_id=auth.uid() and role=any($1))$$;
grant usage on schema auth,private to authenticated;
create table public.plato_id_scanner_access(user_id uuid primary key references auth.users(id),email text not null,status text not null default 'pending' check(status in ('pending','approved','rejected','disabled')),requested_at timestamptz not null default now(),reviewed_at timestamptz,reviewed_by uuid);
alter table public.plato_id_scanner_access enable row level security;
grant select,insert,update on public.plato_id_scanner_access to authenticated;
create policy scanner_read on public.plato_id_scanner_access for select to authenticated using(user_id=auth.uid() or private.has_role(array['owner']));
create policy scanner_self_request on public.plato_id_scanner_access for insert to authenticated with check(user_id=auth.uid() and status='pending' and reviewed_by is null and reviewed_at is null);
create policy scanner_owner_update on public.plato_id_scanner_access for update to authenticated using(private.has_role(array['owner'])) with check(private.has_role(array['owner']));
insert into auth.users values ('00000000-0000-0000-0000-000000000001','a@example.test',now()),('00000000-0000-0000-0000-000000000002','b@example.test',now()),('00000000-0000-0000-0000-000000000003','owner@example.test',now()),('00000000-0000-0000-0000-000000000004','unverified@example.test',null),('00000000-0000-0000-0000-000000000005','existing@example.test',now()),('00000000-0000-0000-0000-000000000006','otherowner@example.test',now());
insert into public.user_roles values ('00000000-0000-0000-0000-000000000003','owner'),('00000000-0000-0000-0000-000000000006','owner');
\ir 20261223170000_cm135_scanner_owner_access.sql
do $$begin if has_function_privilege('anon','public.scanner_owner_set_operator_access(uuid,text)','execute') then raise exception 'anon execute granted'; end if; end$$;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$begin
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000001','approved');raise exception 'self-grant';exception when insufficient_privilege then null;end;
 begin insert into public.plato_id_scanner_access(user_id,email,status) values(auth.uid(),'a@example.test','approved');raise exception 'direct self-grant';exception when insufficient_privilege then null;end;
 insert into public.plato_id_scanner_access(user_id,email) values(auth.uid(),'a@example.test');
end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $$declare t timestamptz;begin
 select requested_at into t from public.plato_id_scanner_access where email='a@example.test';
 if public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000001','approved')<>'approved' then raise exception 'pending not approved';end if;
 if not exists(select 1 from public.plato_id_scanner_access where email='a@example.test' and status='approved' and reviewed_by=auth.uid() and reviewed_at is not null and requested_at=t) then raise exception 'request history lost';end if;
 if public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000002','approved')<>'approved' then raise exception 'direct assignment failed';end if;
 if public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000002','disabled')<>'disabled' then raise exception 'disable failed';end if;
 if public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000002','approved')<>'approved' then raise exception 'reactivation failed';end if;
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000004','approved');raise exception 'unverified accepted';exception when insufficient_privilege then null;end;
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000099','approved');raise exception 'nonexistent accepted';exception when insufficient_privilege then null;end;
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000006','approved');raise exception 'owner accepted';exception when insufficient_privilege then null;end;
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000002','suspended');raise exception 'invalid status accepted';exception when invalid_parameter_value then null;end;
 if (select count(*) from public.plato_id_scanner_access)<>2 then raise exception 'unexpected access row';end if;
end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$declare n integer;begin
 if (select count(*) from public.plato_id_scanner_access)<>1 then raise exception 'cross operator view';end if;
 update public.plato_id_scanner_access set status='disabled';get diagnostics n=row_count;if n<>0 then raise exception 'operator modified access';end if;
 begin perform public.scanner_owner_set_operator_access('00000000-0000-0000-0000-000000000001','disabled');raise exception 'operator revoked other';exception when insufficient_privilege then null;end;
end$$;
reset role;
do $$begin if (select count(*) from public.user_roles)<>2 then raise exception 'site roles changed';end if;end$$;
select 'CM135_SCANNER_OWNER_ACCESS_PASS';
