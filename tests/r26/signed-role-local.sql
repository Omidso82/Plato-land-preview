\set ON_ERROR_STOP on
-- Only applied to the disposable Work9 R02 local fixture on CI.
-- Role lookup and SELECT boundary predicates copied from the read-only
-- Production catalogue inspected on 2026-12-19 (no real records/key).
create schema if not exists private;
create or replace function private.has_role(required_roles text[])
returns boolean language sql stable security definer set search_path to ''
as $function$
  select exists (
    select 1 from public.user_roles r
    where r.user_id = (select auth.uid()) and r.role = any(required_roles)
  );
$function$;
revoke all on function private.has_role(text[]) from public;
grant usage on schema private to authenticated;
grant execute on function private.has_role(text[]) to authenticated;
alter table public.tournament_manager_access enable row level security;
drop policy owner_access_read on public.tournament_manager_access;
create policy tournament_manager_access_select_owner_or_assignee
on public.tournament_manager_access for select to authenticated
using ((select private.has_role(array['owner']::text[])) or user_id = (select auth.uid()));
create or replace function public.current_user_role()
returns text language sql stable security invoker set search_path to ''
as $function$
  select case
    when exists (
      select 1 from public.user_roles ur
      where ur.user_id=(select auth.uid())
        and ur.role in ('owner','مالک کل')
    ) then 'owner'
    when exists (
      select 1 from public.tournament_manager_access a
      where a.user_id=(select auth.uid())
    ) then 'tournament_admin'
    else (
      select ur.role from public.user_roles ur
      where ur.user_id=(select auth.uid())
      limit 1
    )
  end;
$function$;
create table public.plato_id_scanner_access(
 user_id uuid primary key references auth.users(id),
 email text not null, status text not null, requested_at timestamptz not null default now(),
 reviewed_at timestamptz, reviewed_by uuid
);
create table public.plato_id_scanner_uploads(
 id uuid primary key default gen_random_uuid(),operator_id uuid not null references auth.users(id),
 storage_path text not null,file_name text not null,content_type text not null default 'image/png',
 file_size bigint not null default 1,status text not null default 'uploaded',
 ocr_result jsonb,created_at timestamptz not null default now()
);
create table public.plato_id_scanner_review_revisions(
 scan_id uuid references public.plato_id_scanner_uploads(id), status text not null
);
alter table public.plato_id_scanner_access enable row level security;
alter table public.plato_id_scanner_uploads enable row level security;
alter table public.plato_id_scanner_review_revisions enable row level security;
revoke all on public.plato_id_scanner_access,public.plato_id_scanner_uploads,public.plato_id_scanner_review_revisions from public,anon,authenticated;
grant select on public.plato_id_scanner_access,public.plato_id_scanner_uploads,public.plato_id_scanner_review_revisions to authenticated;
grant all on public.plato_id_scanner_access,public.plato_id_scanner_uploads,public.plato_id_scanner_review_revisions to service_role;
create policy scanner_access_read_self_or_owner on public.plato_id_scanner_access for select to authenticated
using (user_id=(select auth.uid()) or (select private.has_role(array['owner'::text])));
create policy scanner_uploads_read_owner_or_approved_all on public.plato_id_scanner_uploads for select to authenticated
using (private.has_role(array['owner'::text]) or (operator_id=auth.uid() and exists (
 select 1 from public.plato_id_scanner_access a where a.user_id=auth.uid() and a.status='approved'
)));
-- The real owner guard and SELECT body, restricted to disposable local identities.
create or replace function public.admin_list_site_users()
returns table(user_id uuid,email text,display_name text,plato_id text,created_at timestamptz,last_sign_in_at timestamptz)
language plpgsql security definer set search_path to '' as $function$
begin
  if auth.uid() is null or not private.has_role(array['owner']::text[]) then
    raise exception 'Not authorized' using errcode = '42501';
  end if;
  return query
  select u.id,u.email::text,p.display_name,p.plato_id,u.created_at,u.last_sign_in_at
  from auth.users u left join public.profiles p on p.id=u.id order by u.created_at desc;
end;
$function$;
revoke all on function public.admin_list_site_users() from public,anon;
grant execute on function public.admin_list_site_users() to authenticated;
notify pgrst,'reload schema';
