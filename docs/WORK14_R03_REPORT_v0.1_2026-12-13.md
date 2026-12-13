# PLATO LAND — Work 14 — R03 Report

**Task:** PLATO-STABILITY-WORK14-20261213  
**Checkpoint:** R03 — isolated implementation and acceptance preparation  
**Date:** 2026-12-13  
**Website PR:** #447, branch `stability/work14-r02`, draft/open/unmerged  
**Baseline:** AUTH R15 `fd084877c9baf036a713367153c413a40440fe5b`  
**Production rollback reference:** `BACKUP_RUN_ID=49044354449`

## Safeguards

No merge, Production domain release, Production database migration/write, tournament data mutation, PR #443 change, paid service, or Work 13 activity was performed. Player Club remains paused. No heavy Supabase log query was made. Existing AUTH R15/R01/R02 passing checks were not repeated unless changed code required it.

## R114 release independence

The Operations repo `Omidso82/PLATO-LAND-IR-Operations` now has draft PR #344, branch `stability/work14-r03-independent-ir-artifact`, head `1fe1add412f19d0ce0bb56c840d87c2712418e1a`. It removes current-ORG byte parity as a prerequisite to IR deployment by binding R114 prepare/deploy to an owner-approved source PR/SHA and approved artifact SHA-256, with a versioned manifest, exact package file set, per-file hashes, Node 20 and `npm ci`. Existing owner approval, source allowlist, backup, explicit deploy and rollback checks remain. New-format snapshots are checked locally against their hashes; legacy snapshots retain the existing ORG parity fallback. No R114 release workflow was dispatched.

Positive/negative R114 self-test passed locally (`py_compile` and self-test) and GitHub Actions run 49089197911 passed. Coverage includes provenance, version, PR identity, exact changed-file set, tampering rejection, snapshot integrity, and R447 candidate gate. Manual release paths remain separate: ORG via manual GitHub Pages dispatch on main; IR via R114 prepare + owner approval + exact source/artifact approval + deploy, with saved backup and explicit rollback; XYZ via owner-approved manual Cloudflare Pages deployment. Ordinary merge/push cannot publish ORG or XYZ. Production automatic deployment for `plato-land-mirror` remains paused; no XYZ release occurred.

## PROFILE-COMP-01 evidence and proposal

Source migrations confirm the existing central bank `plato_land_temp_players`, series entries `plato_land_temp_player_entries` for Series 2/3, and alias history `plato_land_temp_player_id_history`; Series 4 is stored separately in `plato_land_series4_registration_requests` and contains no Auth UID. Modern registrations use `registrations.player_id=auth.uid()`. Legacy entries have stable internal player UUIDs but no trustworthy account linkage; `profiles.plato_id` equality is not proof of account ownership. The profile hub currently queries only modern `registrations` by the active Auth UID, so it cannot discover these legacy entries. The role-specific source data and RLS confirm the missing link is a structural gap, not a Manch-only role filter. No Production account rows were read.

Added `tests/profile-comp-01-identity-link.sql`, wired into the existing PostgreSQL 17 CI job. The fixture models the existing bank and history, explicit owner-attested Auth UID links with audit, personal-history RPC, legacy aliases and separately stored Series 4 requests. It uses synthetic accounts and rows, runs in a throwaway database and rolls back. Test checks cover owner/manager access, unlinked account (including matching Plato ID), conflicting UID, current/old aliases, status preservation, anonymous denial, no direct bank/audit access, and cross-player isolation. The test passed in GitHub Actions run 49089735172, job `series4-postgres-rpc`, after two harness corrections: shared service roles are reused, and audit assertions run outside the authenticated role; the owner fixture now links to the UID used by its query. This is a tested proposal only, not a Production migration.

**Production approval plan:** do not backfill by matching Plato IDs. First approve an operator workflow and independent account evidence (owner-reviewed evidence reference, confirmation of active Auth UID, and two-person/owner approval for ambiguous or conflicting records). Add nullable unique `auth_user_id` plus `linked_by/linked_at` to the canonical bank and a restricted append-only audit record; do not modify registration, match, result, score, or ranking rows. A security-definer RPC must expose only the current UID’s linked player history, join Series 2/3 by canonical player UUID, and Series 4 by approved normalized aliases. Keep identity linking owner-only; managers must not gain access to all personal histories. Apply in a staging clone, snapshot first, test ambiguity/duplicate handling and RLS, then request separate Production approval. Rollback must drop only the new RPC/policy/columns after restoring previous code; no data deletion or tournament changes. No Production migration or association was performed.

## R02 fixes and Preview

R02 UI fixes remain on PR #447: AUTH-UI-01 duplicate confirmation copy removed; AUTH-UI-02 guest sign-in gate and same-tournament return; REG-UI-01 technical form copy removed while image requirement follows tournament setting. The existing profile hub continues to protect modern rows by active UID.

Cloudflare produced a restricted branch Preview for commit `93cb1085c035d2d413ff26b2fc579860a548fdb4`: `https://stability-work14-r02.plato-land-preview.pages.dev` (specific deployment URL at that time: `https://71ab2151.plato-land-preview.pages.dev`). The Preview is protected by Cloudflare Access. Its Preview environment has no `VITE_SUPABASE_URL` / `VITE_SUPABASE_PUBLISHABLE_KEY`; the frontend therefore falls back to the Production Supabase project. Do not sign in, resend email, or submit registration on this Preview. It is not safe for functional owner acceptance. A staging-backed preview requires the existing staging URL/publishable key and an exact staging Auth redirect allowlist. Applying these environment/Auth changes requires separate security-sensitive approval. No account/email/registration action was taken.

## CI and release evidence

Functional R03 code and synthetic PostgreSQL test: `93cb1085c035d2d413ff26b2fc579860a548fdb4`. Finalized report-only head before this last report update: `0587e73da32c90907df7e9dc2d0079dc624865d8`. GitHub Actions run 49089981518 passed `verify` (including configured read-only mobile integration), `series4-postgres-rpc`, and `work9-r02-staging-edge-cors`; `work9-r02-local-playwright-e2e` and `general-knockout-postgres-e2e` were skipped by configured conditions. Build/typecheck run 49089981534 and build run 49089981552 passed. Cloudflare branch previews for `plato-land-preview`, `plato-land-mirror`, `plato-land-media-pages`, and `plato-land-media-endpoint` succeeded; the Worker check resolved to the branch-preview path. GitHub Pages deploy job was skipped. The latest restricted app Preview is `https://8471389e.plato-land-preview.pages.dev` (branch URL: `https://stability-work14-r02.plato-land-preview.pages.dev`); it still has no staging Supabase override and must not be used for auth/registration.

Previously verified R02 checks remain: clean `npm ci`, production `npm audit --omit=dev` with 0 findings, AUTH redirect 5/5, Auth profile 6/6, release separation 2/2, R02 contracts 4/4, TypeScript and Vite build passed. Existing Vite large-chunk warning remains.

## Acceptance status

- [x] R114 provenance/tampering test and independent IR artifact design; PR #344 CI green, unmerged.
- [x] Synthetic identity-link isolation test passes on PostgreSQL 17 CI; no Production migration.
- [x] PR #447 Preview and Cloudflare Access configuration inspected; no Production Supabase action attempted.
- [ ] Safe Staging-backed Preview and owner iPhone acceptance of email resend, same-tournament return, profile fill, simplified form and personal history.
- [x] Final `verify` job and configured CI results; PR head and Preview URL read back.
- [ ] Central-management approval of per-account Production evidence/link policy and migration plan.

Both PRs remain unmerged. No domain Production release, database write, tournament data change, or security-gate bypass occurred.
