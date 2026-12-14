-- Test-only RLS policy for the disposable local Supabase service.
-- Mirrors the owner-only tournament update contract; never applied outside this runner.
grant insert,update on public.tournaments to authenticated;
drop policy if exists r05_owner_tournament_insert on public.tournaments;
create policy r05_owner_tournament_insert on public.tournaments
 for insert to authenticated
 with check (exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('owner','مالک کل')));
drop policy if exists r05_owner_tournament_update on public.tournaments;
create policy r05_owner_tournament_update on public.tournaments
 for update to authenticated
 using (exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('owner','مالک کل')))
 with check (exists(select 1 from public.user_roles r where r.user_id=auth.uid() and r.role in ('owner','مالک کل')));

-- Synthetic public game catalog needed by the real public tournament route.
create table if not exists public.site_games(
 id uuid primary key,slug text not null unique,name text not null,description text not null default '',
 image_url text,enabled boolean not null default true,is_mixed boolean not null default false,
 included_game_slugs text[] not null default '{}',sort_order integer not null default 0,
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 created_by uuid
);
grant select on public.site_games to anon,authenticated;
alter table public.site_games enable row level security;
drop policy if exists r05_public_enabled_games on public.site_games;
create policy r05_public_enabled_games on public.site_games for select to anon,authenticated using(enabled);
insert into public.site_games(id,slug,name,description,enabled,is_mixed,included_game_slugs,sort_order)
values('51000000-0000-4000-8000-000000000001','manch','منچ','R05 local synthetic game',true,false,'{}',1)
on conflict(id) do nothing;

notify pgrst,'reload schema';
