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

Cloudflare branch Preview uses a staging-only Supabase configuration (`vgezfuztgzxbmvkmaoqn`) and is protected by a Cloudflare Access policy. The stable owner URL is `https://stability-work14-r02.plato-land-preview.pages.dev`; current deployment for report head `21d30b49cea785bad80c60559262e1d8a07e118c` was `https://8471389e.plato-land-preview.pages.dev`. Preview runtime has the staging URL/publishable key and `VITE_PLATO_PREVIEW=true`; it does not point at Production. Read-only inspection of Staging Auth URL Configuration showed only `https://platoland.ir/account/` and an older one-off Preview callback `https://c80f140d.plato-land-preview.pages.dev/account/` in its allowlist. R03 code now sends signup and resend callbacks to the exact stable branch host, and handles that callback once by returning to login; unit coverage includes positive exact-host and negative other-branch checks. The current allowlist still lacks `https://stability-work14-r02.plato-land-preview.pages.dev/account/`, so real confirmation/resend acceptance remains blocked until that exact staging-only redirect is approved and added. No broad wildcard was requested. No account, email, or registration was submitted.

## CI and release evidence

Auth redirect fix is implemented locally on top of head `21d30b49cea785bad80c60559262e1d8a07e118c`; local `npm run typecheck`, `npm run test:auth-redirect` (5/5), and `npm run build` passed. Previous website head `0587e73da32c90907df7e9dc2d0079dc624865d8` had all GitHub checks green: run 49090227610 passed verify, synthetic PostgreSQL, and staging CORS; run 49090227644 passed TypeScript/build; run 49090227618 passed build; conditional E2E jobs were skipped. Cloudflare branch previews for `plato-land-preview`, `plato-land-mirror`, `plato-land-media-pages`, and `plato-land-media-endpoint` succeeded; Worker check resolved to branch-preview path. GitHub Pages deploy job was skipped. Fresh CI for the exact-host auth redirect change is pending. The current staged Preview link remains `https://stability-work14-r02.plato-land-preview.pages.dev` and requires Cloudflare Access.

Previously verified R02 checks remain: clean `npm ci`, production `npm audit --omit=dev` with 0 findings, AUTH redirect 5/5, Auth profile 6/6, release separation 2/2, R02 contracts 4/4, TypeScript and Vite build passed. Existing Vite large-chunk warning remains.

## Acceptance status

- [x] R114 provenance/tampering test and independent IR artifact design; PR #344 CI green, unmerged.
- [x] Synthetic identity-link isolation test passes on PostgreSQL 17 CI; no Production migration.
- [x] Preview uses the Staging Supabase project and is protected by Cloudflare Access; Production is not targeted.
- [ ] Add the exact stable R03 callback to the Staging Auth redirect allowlist; then owner iPhone acceptance of resend/confirmation, same-tournament return, profile fill, simplified form and personal history.
- [x] Final `verify` job and configured CI results; PR head and Preview URL read back.
- [ ] Central-management approval of per-account Production evidence/link policy and migration plan.

Both PRs remain unmerged. No domain Production release, database write, tournament data change, or security-gate bypass occurred.


## Final status update — 2026-12-13

Verified website branch head: `4f78a12e5e824296585dd5267f517aeb0da6436a`; PR #447 remains draft/open/unmerged. The R03 exact-host Auth callback code is on this head. Local callback tests passed 5/5, and local TypeScript, Vite build, and diff checks passed. CI run 49091003177 (Temporary Player Bank validation) passed; 49091003140 (Deploy PLATO LAND website) completed successfully with the GitHub Pages deploy job skipped; 49091003198 failed only in the existing guest iPhone integration step against `https://platoland.ir` at Chrome DevTools `Page.navigate` timeout. The step recorded no HTTP responses, API calls, failed requests, or screenshots. This is a Production-origin browser-navigation timeout, not evidence of a regression in the isolated Staging Preview. Do not treat full CI as green.

The current stable Preview remains `https://stability-work14-r02.plato-land-preview.pages.dev` behind Cloudflare Access and points to Staging project `vgezfuztgzxbmvkmaoqn`. Auth URL Configuration still lacks the exact callback `https://stability-work14-r02.plato-land-preview.pages.dev/account/`; no real sign-up, resend, or email confirmation was submitted. Therefore the owner’s email/iPhone acceptance remains blocked pending adding that exact URL to the Staging allowlist. No wildcard, Production redirect change, Production deployment, or database write was made.

PR #344 remains draft/open and independent: head `1fe1add412f19d0ce0bb56c840d87c2712418e1a`, R114 artifact-integrity positive/negative CI run 49089197911 passed. No R114 release was dispatched. XYZ automatic Production deployments remain paused per Cloudflare read-only inspection; no XYZ release occurred. Identity coverage remains synthetic only; Production linkage and migration await a separate central-management approval plan. No Production identities or rows were inspected.

Acceptance blockers: exact Staging Auth redirect allowlist entry and owner-run real email/iPhone Preview acceptance; resolve or explicitly waive the existing Production-origin CI navigation timeout; central approval of evidence policy before any identity migration. Rollback reference remains `BACKUP_RUN_ID=49044354449`; all production code/data remain at AUTH R15.


## Post-report CI refresh — 2026-12-13

Report-only commit `fde95ce9b3537f9821ce9157f15ee788be72041d` triggered a full fresh workflow run. Build/typecheck run 49091402932 passed, including `npm ci`, TypeScript, Vite build, redirect/profile unit tests, all configured Deno checks, controlled guest iPhone E2E, read-only guest integration from IR, evidence capture, and isolated PostgreSQL 17 identity/RPC suites. Temporary Player Bank validation run 49091403081 passed. Cloudflare deployment workflow run 49091402933 completed successfully; GitHub Pages Production deploy remained skipped. The earlier Chrome navigation timeout on code head `4f78a12e5e824296585dd5267f517aeb0da6436a` was transient; it is not the final CI status. Current branch head was `fde95ce9b3537f9821ce9157f15ee788be72041d` at this verification. Exact Staging Auth callback allowlist entry and owner real email/iPhone acceptance remain outstanding, as do central approval for any Production identity linking. No Production change, merge, or domain release occurred.

## Final branch verification — 2026-12-13

Current website PR #447 head: `4aa6b58fe500b48792e69aad8bdaa1cdefbbf193` (documentation-only commit after the verified code head). Fresh CI for this exact head passed: Build/typecheck and complete `verify` run 49091692206; Temporary Player Bank validation 49091692225; Cloudflare workflow 49091692207. The read-only guest iPhone integration from IR passed. GitHub Pages Production deploy was skipped. PR #447 remains draft/open/unmerged. Exact Staging Auth callback allowlist entry and owner real email/iPhone acceptance remain outstanding. No Production change, merge, or domain release occurred.
