grant delete on table public.plato_temp_upcoming_announcements to authenticated;

drop policy if exists upcoming_owner_delete on public.plato_temp_upcoming_announcements;
create policy upcoming_owner_delete
  on public.plato_temp_upcoming_announcements
  for delete
  to authenticated
  using ((select public.current_user_role()) = 'owner');
