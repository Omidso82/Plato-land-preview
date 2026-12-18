-- Isolated acceptance and explicit production approval required.
begin;
-- Retain CM36 INSERT RLS: authenticated owner, own created_by, draft, registration closed.
grant insert (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
  on public.tournaments to p08_ir_service;
-- Rollback after reverting the form/endpoint:
-- revoke insert (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
--   on public.tournaments from p08_ir_service;
-- CM47: permit read/edit of these existing fields for managed events using the existing owner UPDATE policy.
-- The API restricts edits to closed drafts, locks the row, and checks affected rows.
grant select (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
  on public.tournaments to p08_ir_service;
grant update (title,description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
  on public.tournaments to p08_ir_service;
-- Additional rollback:
-- revoke select (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
--   on public.tournaments from p08_ir_service;
-- revoke update (title,description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
--   on public.tournaments from p08_ir_service;

commit;
