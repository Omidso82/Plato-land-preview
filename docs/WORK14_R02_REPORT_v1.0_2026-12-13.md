# PLATO LAND — Work 14 — R02 Remediation Report

**Task:** PLATO-STABILITY-WORK14-20261213  
**Report:** R02 v1.0 — 2026-12-13  
**Branch:** `stability/work14-r02`  
**Baseline:** `fd084877c9baf036a713367153c413a40440fe5b` (AUTH R15 accepted IR source)  
**Production rollback reference:** `BACKUP_RUN_ID=49044354449`  
**Release state:** no merge, Production deployment, database write, tournament data change, or new paid service was performed. Cloudflare production auto-deploy was disabled for `platoland.xyz`; Preview builds remain enabled.

## 1. Scope and baseline

The working branch was created from the approved AUTH R15 baseline. Source changes are isolated on `stability/work14-r02`; the accepted IR source and rollback reference remain unchanged. No Supabase project was queried or written for this remediation. Existing R01/AUTH R15 browser acceptance was not repeated. Regression tests were run only where the changed behavior or explicit R02 acceptance required them.

## 2. Changes prepared

### Release separation — P1

- `.github/workflows/deploy-preview.yml` now permits its GitHub Pages deploy job only for `workflow_dispatch` on `main`. Pushes and pull requests still build, but do not reach the ORG deploy job.
- GitHub Pages permissions are least-privilege by job: build has `contents:read` and `pages:read`; only the gated deploy job receives `pages:write` and `id-token:write`. The existing `github-pages` protected environment is retained.
- R114 was read from the Operations repository without executing it. Its owner-gated `PREPARE`, `DEPLOY`, and `ROLLBACK` issue workflow remains separate. `scripts/ir-permanent-release.py` verifies `platoland.org` index and every emitted asset against the exact IR candidate (`check_domains`, followed by the `ORG_ASSET_PARITY` result). Consequently IR release depends on ORG having the exact same candidate assets. The safe sequence is manual ORG publication of the approved candidate, parity-checked R114 preparation, then separately owner-gated IR deployment. No R114 gate was changed or weakened.
- Cloudflare dashboard verification identified the `.xyz` project as Pages project `plato-land-mirror` (`platoland.xyz` custom domain), with production branch `main` and automatic production deployments enabled. That setting is now **disabled and saved**. Preview deployments remain enabled for all non-production branches. Current production deployment remains the existing AUTH R15 commit `fd08487`; no production deploy was run. PR checks produced only branch-preview URLs for `stability/work14-r02` on `plato-land-mirror` and `plato-land-preview`, plus a Worker preview build. The GitHub Pages ORG deploy job was skipped.

### AUTH-UI-01 — P2

- Root cause in baseline `src/App.tsx`: the verify-email view contained a static email/inbox/spam paragraph and also rendered `notice`; `registerPlayer` populated `notice` with the same message after signup.
- Signup now switches to the verified-email view with no duplicate notice. The static text remains the single message source and includes the user's email.
- The resend action, success/error status, dark-and-gold styling, login-after-confirmation explanation, and return-to-registration control remain. Resend success is classified as a positive notice by `src/authEmailRedirect.js`.

### AUTH-UI-02 — P1

- A signed-out visitor sees the requested sign-in message and a sign-in button on the tournament registration form.
- Successful login returns to `/?page=register` when the selected tournament remains in the current app state, preserving that tournament selection.
- The submit RPC remains blocked unless there is a live session and `canSubmitTournamentRegistration` confirms the persisted profile belongs to the active authenticated user. Server-side insert policy remains UID-bound; no anonymous registration path was added.
- Existing profile hydration continues to supply the saved name and Plato ID and to disable submit until it is ready.

### REG-UI-01 — P2

- Public registration follow-up text now describes checking status under “مسابقات من” and removes the database/admin implementation detail.
- Screenshot upload guidance is shown only when the selected tournament setting resolves to required. Missing setting currently defaults to required in the frontend and backend (`COALESCE(..., true)` in `20261211163330_tournament_lifecycle_registration_guards.sql`), so legacy rows without a setting continue to show the requirement consistently with server enforcement.

### PROFILE-COMP-01 — P1 — blocked on safe identity linkage

- The current `PlayerTournamentHub` path reads `registrations` using `player_id = user.id`, then attaches tournament, registration members, and published competition snapshots. This is the expected path for current authenticated registrations and works independently of game type when rows use that canonical relation. Role is not used to broaden the account query.
- Migration `20261120104404_plato_land_temporary_player_registry_and_history.sql` stores historical Series 2/3 entries under an internal `plato_land_temp_players.id`, generated from normalized Plato ID. It has no Auth UID relationship. Its registry, entries, and match tables are protected by RLS policies that allow only owner roles to read. The separate Series 4 registration table in `20261123135242_series4_registration_isolated_closed.sql` likewise has no Auth UID and is owner-read-only. The account hub does not query either temporary schema, and ordinary players have no trustworthy Auth-to-legacy-player link.
- This explains a class of missing historical tournament cards across ordinary accounts, including legacy temporary backgammon history. It does not prove which exact legacy row corresponds to the owner's reported backgammon event because no account-scoped Production record was read. The reported Manch registration is consistent with the newer `registrations.player_id=auth.uid()` path. There is no evidence that the R01 section-loading issue is the cause; the query path and source schemas differ.
- Admin/manager RLS can permit wider registration reads for assigned tournament management, but this profile query filters by the current Auth UID. No data from other users is intentionally added to a player profile.
- No Plato-ID-only matching, Migration, RLS change, identity mutation, or Production data read/write was made. Concrete proposal for central-management approval: create one mapping table from `auth.users.id` to `plato_land_temp_players.id` for Series 2/3 bank history, and a second mapping from `auth.users.id` to an exact `plato_land_series4_registration_requests.id` for Series 4. Both mappings are written only by an owner after review of independent evidence that the historical registration belongs to that account; current profile Plato ID may nominate a candidate but is not proof. Enforce unique active ownership and reject conflicts; do not auto-backfill. Expose linked records only through an authenticated `SECURITY DEFINER` RPC keyed exclusively by `auth.uid()` (no user-supplied Plato ID), with `search_path=''`, anon/public execute revoked and narrow safe fields; keep mapping tables owner-write-only and prevent player updates. Before any Production proposal, test synthetic ordinary/admin accounts, unlinked/linked/conflicting identities, every event/game type and registration/match status, account switching, anonymous denial, and cross-user denial. Any Production migration/backfill requires separate management approval. Until then, current authenticated registrations remain visible and legacy unlinked history remains inaccessible.

### Build reproducibility — P2

- Baseline had no `package-lock.json`; `npm install` in CI could resolve transitive dependencies differently across runs.
- Created `package-lock.json` (lockfile v3). Existing direct dependency pins and `rollup` override are unchanged.
- Main CI and deployment workflows now use `npm ci`; the isolated temporary-player validation workflow was updated too. The one explicit temporary Playwright dev dependency remains installed separately with `npm install --no-save --no-package-lock` because it is not part of the production lock.

## 3. Verification evidence

Environment: Node `v24.24.0`, npm `11.21.3`.

- `npm ci --no-audit --no-fund`: passed from the generated lockfile.
- `npm audit --omit=dev --audit-level=high`: passed, 0 production vulnerabilities.
- `npm run test:auth-redirect`: passed, 5 tests.
- `npm run test:auth-profile`: passed, 6 tests.
- `npm run test:release-separation`: passed, 2 tests: manual dispatch from `main` allowed; main push, pull request, and dispatch from R02 branch denied; protected deployment environment and per-job permissions asserted.
- `npm run test:work14-r02`: passed, 4 source-contract regression tests covering confirmation-copy uniqueness, login return path/session-profile guard, screenshot requirement presentation, and historical identity/RLS boundary.
- `npm run typecheck`: passed.
- `npm run build`: passed; Vite reports a pre-existing-size class warning because the main minified JS chunk is about 1.51 MB (gzip 350 KB). No dependency version was changed to address it.
- GitHub Actions for PR #447 completed successfully on head `623e8a37fc3e1282a07b887ff189b57c382f5ab7`: `verify`, `build`, `Typecheck and production build` (Node 20), `series4-postgres-rpc`, and the read-only staging CORS check passed. The ORG deploy job was `skipped`; two unrelated conditional jobs were skipped. Cloudflare branch Preview checks and Worker preview build succeeded.
- The workflow's controlled browser guest E2E ran successfully in the hosted runner; this does not establish a physical iPhone result or a real inbox confirmation. Owner-run iPhone and live email acceptance remain open.
- No live tournament submission, Supabase database access, Production release, or Iran-network test was performed.

## 4. Remaining acceptance items and priorities

| Priority | Item | State / evidence needed |
|---|---|---|
| P1 | `.xyz` release-path acceptance | Automatic production deployment is disabled and preview builds remain active. Cloudflare documents Wrangler as the manual route for a Git-integrated Pages project after pausing automatic deployments; the manual production command was not run. The `.xyz` gate is implemented, but central management should confirm the manual procedure and its approval ownership before release. |
| P1 | PROFILE-COMP-01 legacy history | Blocked pending approved identity-link design and any required migration/data plan. No identity matching by Plato ID alone. |
| P1 | AUTH-UI-02 production interaction | Code and source-contract tests pass; still needs ordinary-user and manager-account iPhone/desktop sign-in, same-contest return, saved profile autofill and server denial verification in an authorized test environment. |
| P2 | AUTH-UI-01 live email flow | Code and unit tests pass; real inbox signup, resend success/error and post-confirmation login need owner acceptance, including iPhone internal-browser path. |
| P2 | Clean Node 20 CI | Passed in PR #447 `Typecheck and production build` on Node 20 using `npm ci`. |
| P2 | Release separation CI | Local positive/negative test passed; PR #447 ORG deploy job was skipped as required. No manual dispatch was run because that would publish ORG. |
| P3 | iPhone and Iran accessibility | Not run in this R02 execution. No access path or owner test evidence was available. |

## 5. Rollback and release protection

- The code rollback point is the unchanged AUTH R15 baseline `fd084877c9baf036a713367153c413a40440fe5b`.
- The accepted IR rollback snapshot remains `BACKUP_RUN_ID=49044354449`; this R02 work did not invoke it or write to IR.
- No merge, ORG/XYZ Production deployment, workflow dispatch, database mutation, or tournament/archives mutation occurred. Cloudflare's `.xyz` production auto-deploy setting was changed from enabled to disabled; branch previews were retained. This is reversible in Cloudflare Branch control. The manual path is via Wrangler, as described by Cloudflare Pages Git integration docs.
- On PR closure/rejection, revert the isolated commit(s) or reset the branch to the baseline. For future ORG/IR release, require approved exact source SHA, run the manual ORG gate, then R114 PREPARE/DEPLOY under its existing owner/title/parity protections. For XYZ, retain automatic production deployments as disabled and use a separately approved `wrangler pages deploy` from the exact reviewed artifact. Re-enabling main auto-deploy would undo this control and is not part of R02.

## 6. Proposed R02 follow-up sequence

1. Review the isolated PR and its successful GitHub CI; keep the PR unmerged pending central acceptance. The `.xyz` production branch is now protected from ordinary merge-triggered deployment.
2. Obtain central-management approval for an explicit legacy identity-link architecture before any schema/data change; then implement and test only after that approval.
3. Run owner-controlled auth/registration acceptance on iPhone with a test account and verify email confirmation, resend, duplicate-copy absence, exact tournament return, saved name/Plato ID, and positive/error notices.
4. Exercise account hub privacy with ordinary and manager roles and synthetic cross-user records; verify Manch/backgammon current and historical states after safe linkage exists.
5. For eventual release, publish the exact approved ORG assets manually, satisfy the existing R114 parity check, prepare and inspect the IR bundle, then use the existing owner-controlled deploy/rollback route. For XYZ, build the exact reviewed artifact and use the separately approved Wrangler command; do not re-enable automatic `main` deployment.
6. Reconcile all final GitHub CI results, commit/PR SHA, external settings evidence, owner acceptance, and rollback references in the project master and architecture map before considering release readiness.

## 7. Repository transfer checkpoint

- Remote implementation commit: `05ed5e0f87b516f5dc58b294f80d77a8b6f812ec` (parent `fd084877c9baf036a713367153c413a40440fe5b`). All 11 changed files were read back through the GitHub Connector and their Git blob SHAs matched the locally tested commit contents.
- Draft review PR: [#447 — PLATO Stability Work 14 R02 remediations](https://github.com/Omidso82/Plato-land-preview/pull/447), base `main`, base SHA `fd084877c9baf036a713367153c413a40440fe5b`, head branch `stability/work14-r02`.
- Draft PR #447 is open and unmerged. GitHub CI passed; Cloudflare produced only Preview branch deployments. The Cloudflare Pages Git integration remains connected, and automatic production deployment is off. It is not a Production release.

## 8. Cloudflare source and setting evidence

- Live dashboard showed `plato-land-mirror`, custom domain `platoland.xyz`, Production branch `main`, automatic production deployments `Enabled` before the change. After saving, the project summary showed `Automatic deployments paused`; the existing Production deployment still points to `fd084877c9baf036a713367153c413a40440fe5b`. All non-production preview branches remain enabled.
- PR #447 Cloudflare checks for `plato-land-mirror` and `plato-land-preview` report `Deployed successfully` with Preview URLs under `*.pages.dev`; the Worker check reports a preview build. `deploy` for GitHub Pages was skipped.
- [Cloudflare Pages Git integration documentation](https://developers.cloudflare.com/pages/configuration/git-integration/) states that after pausing automatic deployments, Wrangler can deploy directly to the Pages project. No Wrangler Production deployment was invoked in R02.
