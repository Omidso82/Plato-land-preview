# PLATO LAND — Work 17 — R01 Public Knockout Recovery

Task ID: `PLATO-MENCH-PUBLIC-KNOCKOUT-20261214`  
Candidate scope: IR only  
Baseline: `3f4da2be22a50f56b0afb5f106d22ffee5230f35`  
Status: Implementation candidate; isolated CI verification pending.

## Approved design basis

The approved Tournament Standard Framework v1.1 (2026-12-12) requires the existing shared tournament components and the primary Supabase database to remain the source of structured tournament data. It prohibits a parallel management panel or a second tournament database. The user-approved Mench rules for this task are direct individual knockout, ordinary matches to 2 points, the final and third-place match to 4 points, semifinal winners advancing to the final, and semifinal losers advancing to the third-place match.

## Findings from the production-code baseline

- `CompetitionVisuals` stores its preview draw in `competition_snapshots`; that snapshot is not the locked draw read by the general knockout RPCs.
- The existing official manager is `TournamentKnockoutManager`. It reads and writes the locked bracket through `tournament_knockout_draws` and the existing tournament-knockout RPCs.
- The public tournament detail modal had no results tab. Its fallback rendered `PublicResults`, which reads `tournament_results` and cannot render the general knockout draw.
- `PublicTournamentKnockout` already reads the existing public-bracket RPC, but the detail modal did not mount it. The public RPC also did not enforce `platform_settings.publicBracket`.
- The existing draw generator built a final but no third-place match. Score validation accepted arbitrary unequal values up to 999 for every game.

The production state supplied by central management remains authoritative for this task: registration is open, the preview draw was removed, and no official knockout stage is stored. No live draw or result was created or changed.

## Candidate changes

- Add a public “نتایج و مرحلهٔ حذفی” tab to the tournament detail modal. It shows the existing results table and, when the owner’s `publicBracket` setting permits it, the existing official knockout bracket.
- Keep `tournament_knockout_draws` and its current RPCs as the only official bracket source. Add an incremental migration that makes the public index and bracket RPC honor `publicBracket=false`; absent settings retain the existing default-visible behavior.
- For Mench tournaments only, extend the existing draw with a third-place match whose slots resolve to the two semifinal losers. Keep normal winner advancement for the final.
- Enforce Mench results on the server and in the manager UI: ordinary winner score exactly 2; final and third-place winner score exactly 4; opponent score below the target.
- Display explicit public registration states, including not-yet-started, ended, and closed.
- Preserve the existing RLS, manager RPC access checks, locked-draw behavior, audit history, PR #451 registration changes, Work 15, and Auth OTP R06.

## Isolated verification plan

The candidate adds automated coverage for 14- and 16-player draws, automatic semifinal winner/loser promotion, final and third-place scores, public visibility settings, removal of a synthetic test draw while registration is reopened, and public registration status. The existing 23-player general knockout integration test remains in place.

Verification result: Targeted isolated verification passed on code commit `dfd093bd34f5c5f44bf11874b821a57665db8b79` (Build and typecheck run 49378893632):
- TypeScript, production build, Auth redirect/profile regressions, and the configured Deno unit suite passed.
- Targeted public knockout unit tests passed, including 14/16 entry brackets and registration lifecycle states.
- Isolated PostgreSQL integration passed: 23-player general knockout; 14- and 16-player Mench brackets; ordinary 2-point and final/third-place 4-point validation; semifinal winner/loser promotion; public names/Plato IDs and results; publicBracket true/false; synthetic draw cleanup after reopening registration.
- Controlled local guest iPhone end-to-end passed at 390×844; the read-only browser guard reported no attempted writes.
- The automatically triggered read-only IR Series 4 mobile check loaded the live page without write attempts but failed two unrelated Series 4 assertions (“saved bracket slots and progression are shown” and “public bracket shows saved qualifier labels and feeder match IDs”). The log shows those checks on the live Series 4 page; this run does not establish a baseline comparison, so the failure is recorded as unresolved/outside the Mench target rather than called a regression or pass.
- The website deployment workflow uploaded its build artifact but skipped the deploy job. An automatic Cloudflare Pages branch preview was created; no .ir/.org/.xyz production deployment or database write occurred.

## Candidate and release gate

Draft PR #457: https://github.com/Omidso82/Plato-land-preview/pull/457  
Branch: `work17/general-knockout-public-recovery-20261214`  
Code commit verified above; the latest branch head is a test-fixture/documentation-only follow-up.

The exact R114 PREPARE bundle and hashes are not yet available. The existing R114 procedure requires the exact merged candidate SHA; PR #457 remains draft/unmerged, and no merge or production-capable action was taken. Therefore the code candidate is ready for central review, while official R114 PREPARE and any deployment remain pending the approved merge/source SHA and management’s release decision. Registration remains open; no real bracket, score, or tournament data was created or changed.

## Release gate

Release remains blocked until central management reviews the exact candidate and approves the merge/source SHA needed for R114 PREPARE. Final R114 deployment requires a separate management approval and exact artifact binding. This document and the code candidate do not authorize deployment.
