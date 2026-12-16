-- R19 rollback is fail-safe: disable new resets, retain archive and restore RPC.
-- No archive rows, histories, draws, registrations or audit entries are deleted.
begin;
revoke all on function public.tournament_knockout_reset_test_draw(uuid,text)
  from public, anon, authenticated, service_role;
commit;
