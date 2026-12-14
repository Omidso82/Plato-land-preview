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
