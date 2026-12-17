\set ON_ERROR_STOP on
create role authenticated;
create schema auth;
create schema private;
create schema storage;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function private.has_role(text[]) returns boolean language sql stable as $$select auth.uid()='00000000-0000-0000-0000-000000000003'::uuid$$;
create function storage.foldername(text) returns text[] language sql immutable as $$select (string_to_array($1,'/'))[1:2]$$;

create table public.plato_id_scanner_access(user_id uuid,status text);
create table public.plato_id_scanner_uploads(id uuid primary key,operator_id uuid,storage_path text);
create table public.plato_id_scanner_ocr_attempts(scan_id uuid);
create table public.plato_id_scanner_ocr_jobs(scan_id uuid);
create table public.plato_id_scanner_review_revisions(scan_id uuid);
create table storage.objects(bucket_id text,name text);
alter table public.plato_id_scanner_uploads enable row level security;
alter table storage.objects enable row level security;
create policy scanner_uploads_read_owner_or_approved_all on public.plato_id_scanner_uploads for select to authenticated using(true);
create policy scanner_uploads_delete_owner_or_approved_all on public.plato_id_scanner_uploads for delete to authenticated using(true);
create policy scanner_storage_read_owner_or_approved_all on storage.objects for select to authenticated using(true);
create policy scanner_storage_delete_owner_or_approved_all on storage.objects for delete to authenticated using(true);
grant usage on schema auth,private,storage to authenticated;
grant select on public.plato_id_scanner_access to authenticated;
grant select,delete on public.plato_id_scanner_uploads,storage.objects to authenticated;
insert into public.plato_id_scanner_access values ('00000000-0000-0000-0000-000000000001','approved'),('00000000-0000-0000-0000-000000000002','approved');
insert into public.plato_id_scanner_uploads values ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001/a/x.jpg'),('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002/b/x.jpg');
insert into storage.objects select 'plato-id-scans',storage_path from public.plato_id_scanner_uploads;
\ir SCANNER-SEC-01.candidate.sql
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$declare n integer; begin
 if (select count(*) from public.plato_id_scanner_uploads)<>1 or (select count(*) from storage.objects)<>1 then raise exception 'operator A visibility'; end if;
 delete from public.plato_id_scanner_uploads where id='10000000-0000-0000-0000-000000000002'; get diagnostics n=row_count; if n<>0 then raise exception 'cross row delete'; end if;
 delete from storage.objects where name like '00000000-0000-0000-0000-000000000002/%'; get diagnostics n=row_count; if n<>0 then raise exception 'cross file delete'; end if;
 begin perform public.delete_plato_id_scanner_upload('10000000-0000-0000-0000-000000000002'); raise exception 'unexpected success'; exception when raise_exception then if sqlerrm<>'Scanner image not found' then raise; end if; end;
end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$begin if (select count(*) from public.plato_id_scanner_uploads)<>1 or (select count(*) from storage.objects)<>1 then raise exception 'operator B visibility'; end if; end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $$begin if (select count(*) from public.plato_id_scanner_uploads)<>2 or (select count(*) from storage.objects)<>2 then raise exception 'owner visibility'; end if; end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$declare n integer; begin delete from storage.objects; get diagnostics n=row_count; if n<>1 then raise exception 'own storage delete'; end if; perform public.delete_plato_id_scanner_upload('10000000-0000-0000-0000-000000000001'); end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $$begin if (select count(*) from public.plato_id_scanner_uploads)<>1 or (select count(*) from storage.objects)<>1 then raise exception 'other operator data lost'; end if; perform public.delete_plato_id_scanner_upload('10000000-0000-0000-0000-000000000002'); end$$;
reset role;
select 'SCANNER_ISOLATION_PASS';
