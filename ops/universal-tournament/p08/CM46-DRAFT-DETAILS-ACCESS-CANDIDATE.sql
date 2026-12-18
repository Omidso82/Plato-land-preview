-- Isolated acceptance and explicit production approval required.
-- Retain CM36 INSERT RLS: authenticated owner, own created_by, draft, registration closed.
grant insert (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
  on public.tournaments to p08_ir_service;
-- Rollback after reverting the form/endpoint:
-- revoke insert (description,rules,prize_details,registration_starts_at,registration_ends_at,starts_at)
--   on public.tournaments from p08_ir_service;
