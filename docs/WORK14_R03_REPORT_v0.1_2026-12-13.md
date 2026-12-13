# PLATO LAND — Work 14 — R03 Report

**Task:** PLATO-STABILITY-WORK14-20261213  
**Checkpoint:** R03 — isolated implementation and acceptance preparation  
**Date:** 2026-12-13  
**Website PR:** #447 (`stability/work14-r02`; based on AUTH R15 `fd084877c9baf036a713367153c413a40440fe5b`)  
**Production rollback reference:** `BACKUP_RUN_ID=49044354449`

## Scope and safeguards

No merge, Production domain release, Production database migration/write, tournament data mutation, PR #443 change, paid service, or Work 13 activity was performed. Player Club remains paused. No heavy Supabase log query was made. Existing AUTH R15/R01/R02 passing checks were not repeated unless changed code required it.

## PROFILE-COMP-01 implementation proof

The production sources already use the central player bank and its historical ID table for legacy temporary-series records; newer registrations use Auth UID directly. The historical bank does not currently have a trustworthy Auth UID relationship. Plato ID/profile equality alone is not ownership evidence. No migration or Production record access was performed.

Added `tests/profile-comp-01-identity-link.sql`, a fully synthetic PostgreSQL 17 model, and wired it into the existing PostgreSQL CI job. The model uses the existing central bank/history concepts, an owner-authorized and audited explicit link, unique Auth UID, and a personal-history RPC. Tests cover owner and manager, linked/unlinked accounts, conflicting Auth UID, old/new IDs, status preservation, anonymous denial and cross-player isolation. The fixture runs in a throwaway database and rolls back. Its result is pending the GitHub Actions run for the resulting commit; no local PostgreSQL executable was available in the execution environment.

This is a proof of the proposed authorization model, not a production schema migration. Before any Production implementation, central management must approve: evidence and operator workflow for each identity link; immutable audit retention; verified table/RPC mapping across all backgammon series; migration/rollback SQL; and account recovery/unlink policy. No records should be backfilled by Plato ID guesswork.

## Release independence

R114 currently verifies bundle integrity but also fetches the current ORG site and requires byte parity during IR deploy and rollback. This makes IR release depend on ORG availability/state. The approved fix is to bind prepare/deploy/rollback to an owner-approved source SHA and artifact SHA-256, validate a complete per-file manifest and exact file set, and retain backup verification. New-format snapshots can be verified locally; legacy snapshots retain the existing parity fallback. ORG parity is not removed as a general security gate for workflows that still require it.

The Operations repository change is isolated in `stability/work14-r03-independent-ir-artifact`; its PR and check result are to be recorded here after creation. No release workflow was dispatched. Manual release procedures remain owner-gated and separate: ORG via manual GitHub Pages dispatch on main; IR via R114 prepare, artifact/source approval, explicit deploy and rollback gates; XYZ via owner-approved manual Cloudflare Pages deployment. Routine merge/push must not publish XYZ.

## Preview safety and owner acceptance

The existing Cloudflare `plato-land-mirror` preview uses no Preview-specific Supabase variables and the frontend defaults to the Production Supabase project. That preview is unsafe for the requested account/profile acceptance and must not be used to sign in or submit registration. A safe owner test requires an isolated staging Supabase configuration and staging-only Auth redirect allowlist. Until the separate Cloudflare project is verified/configured for Staging, no preview is represented as safe and no email or registration action is attempted. A public preview may be used for visual-only checks only after confirming it contains no Production credentials/data path.

R02 UI fixes remain on PR #447: AUTH-UI-01 email confirmation copy; AUTH-UI-02 guest gate and return-to-selected-tournament; REG-UI-01 simplified form copy. Owner acceptance remains open for resend success/error, same-tournament return, profile auto-fill and personal tournament cards on a safe iPhone Preview.

## Build and regression

Previously verified on R02: clean `npm ci`; production `npm audit --omit=dev` with 0 findings; AUTH redirect 5/5; Auth profile 6/6; release separation 2/2; R02 UI contracts 4/4; TypeScript and Vite build passed. Existing CI for the prior PR head passed. These checks are not claimed for this R03 head until the updated GitHub checks complete. The new synthetic PostgreSQL test is likewise pending CI. Existing Vite large-chunk warning remains.

## Acceptance status

- [ ] R114 independent artifact verification and Operations PR CI green.
- [ ] PR #447 R03 commit CI green, including synthetic PostgreSQL isolation test.
- [ ] Safe Staging-backed Preview, verified not to call Production Supabase.
- [ ] Owner iPhone acceptance of email resend, registration return/profile fill, simplified form and personal tournament history.
- [ ] Central-management approval of any Production identity migration/association plan.
- [ ] Final source SHA, CI run IDs, Preview URL and rollback review appended after evidence is available.

No item above implies a Production release. PRs remain unmerged.
