-- R02: allow owner-only removal of upcoming announcement rows.
-- The table already has owner-only insert/update/read policies and a public
-- visible-row policy. Keep the public view unchanged; DELETE is explicit.
grant delete on table public.plato_temp_upcoming_announcements to authenticated;

drop policy if exists upcoming_owner_delete on public.plato_temp_upcoming_announcements;
create policy upcoming_owner_delete
  on public.plato_temp_upcoming_announcements
  for delete
  to authenticated
  using ((select public.current_user_role()) = 'owner');
