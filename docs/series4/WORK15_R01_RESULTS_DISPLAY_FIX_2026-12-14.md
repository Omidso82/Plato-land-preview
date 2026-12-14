# PLATO LAND Work 15 — R01 Results Display Fix

**Task ID:** PLATO-S4-RESULTS-DISPLAY-20261214  
**Date:** 2026-12-14  
**Scope:** Public Series 4 group match result rendering for days 1–2.  
**Production project:** Supabase `dfrppbapaaydbjeflozw` (read-only audit only).

## Baseline and diagnosis

- Repository: `Omidso82/Plato-land-preview`
- Main baseline reviewed: `b8be1ab05b0729c78e895ade58d3cf4e75d06628`
- Live IR, ORG and XYZ `/series4/` pages showed the same match layout and public result data.
- Root cause: the page is RTL, while the result pair was emitted in A:B order without an LTR isolation. The players are laid out with Player A on the right and Player B on the left. The browser's bidi presentation made the adjacent score appear associated with the opposite player.
- The match result cards did not change the stored score order. The existing group standings calculator associates `score_a` with Player A and `score_b` with Player B; the production qualification RPC also consumes A/B fields directly. No ranking or qualification defect was found from this visual issue.
- Current-player-ID projection can display current aliases for historical IDs; that is an existing identity projection and was not changed by this fix.

## Production record audit (read-only)

A fresh SELECT from `public.plato_land_series4_group_match_results` for 2026-12-12 and 2026-12-13 returned 32 rows, 16 per day; every row was `completed`. Each ID and score pair was compared with the public card's contestants and scores. No production result was edited. `S4-E-4` is at version 3; the other 31 records are at version 2.

| Day | Match | Player A | A | Player B | B |
|---|---|---|---:|---|---:|
| 1 | S4-A-1 | omd82 | 6 | imanA345 | 4 |
| 1 | S4-A-2 | M4H67 | 1 | mahmhudd50 | 5 |
| 1 | S4-B-1 | P0uri4 | 5 | AhmadAhmad39 | 0 |
| 1 | S4-B-2 | 1MAHSA383 | 3 | lleiila | 5 |
| 1 | S4-C-1 | Taniiia94 | 4 | 1M1M | 5 |
| 1 | S4-C-2 | 1TRANE | 6 | 0Sahraa0 | 2 |
| 1 | S4-D-1 | ghashang | 5 | _MHNAZ | 0 |
| 1 | S4-D-2 | _z50_ | 5 | _ghasedak_2 | 0 |
| 1 | S4-E-1 | AliValersa21 | 5 | S93 | 2 |
| 1 | S4-E-2 | 95m | 4 | _Rz_ | 5 |
| 1 | S4-F-1 | Amirho3in50 | 7 | 4grin | 0 |
| 1 | S4-F-2 | ZE_IM | 5 | rahel_paradz | 0 |
| 1 | S4-G-1 | Morphin1400 | 5 | Mooji_A | 0 |
| 1 | S4-G-2 | h3n____ | 5 | _EHN_ | 3 |
| 1 | S4-H-1 | _sir_1 | 5 | fatiimaah07 | 0 |
| 1 | S4-H-2 | _negari_ | 0 | heshmat64 | 5 |
| 2 | S4-A-3 | omd82 | 5 | mahmhudd50 | 0 |
| 2 | S4-A-4 | M4H67 | 5 | imanA345 | 2 |
| 2 | S4-B-3 | P0uri4 | 5 | lleiila | 4 |
| 2 | S4-B-4 | 1MAHSA383 | 0 | AhmadAhmad39 | 5 |
| 2 | S4-C-3 | Taniiia94 | 5 | 0Sahraa0 | 0 |
| 2 | S4-C-4 | 1TRANE | 5 | 1M1M | 4 |
| 2 | S4-D-3 | ghashang | 5 | _ghasedak_2 | 3 |
| 2 | S4-D-4 | _z50_ | 5 | _MHNAZ | 0 |
| 2 | S4-E-3 | AliValersa21 | 3 | _Rz_ | 6 |
| 2 | S4-E-4 | 95m | 5 | S93 | 3 |
| 2 | S4-F-3 | Amirho3in50 | 5 | rahel_paradz | 1 |
| 2 | S4-F-4 | ZE_IM | 5 | 4grin | 0 |
| 2 | S4-G-3 | Morphin1400 | 5 | _EHN_ | 1 |
| 2 | S4-G-4 | h3n____ | 5 | Mooji_A | 0 |
| 2 | S4-H-3 | _sir_1 | 5 | heshmat64 | 2 |
| 2 | S4-H-4 | _negari_ | 5 | fatiimaah07 | 0 |

## Change candidate

- Branch: `work15/s4-rtl-score-display`
- PR: #449 — https://github.com/Omidso82/Plato-land-preview/pull/449
- Main source change: `src/Series4PublicDashboard.tsx` only. Isolate score pair with `dir="ltr"`, visually emit B:A so the physical left score matches the left-hand Player B, and provide an explicit accessible label naming Player A/B and their respective scores.
- Test change: `tests/series4-iphone-local-e2e.mjs` asserts the completed synthetic fixture shows B:A, LTR direction, Player A on the right, and accessible A/B score association.
- No tournament rule, stored result, ranking/qualification calculation, rewards club, database schema, or migration was changed.
- Code commit: `e7c16b0aa9093755274d432c00d6336adf44c3be`
- Latest candidate commit before this report: `ba382f8d096f982d8a363b1844f4c225d5cb1488`

## Verification

- GitHub Actions Build and typecheck run **49229981871** (run #2175): **success**.
- Passed: npm ci, TypeScript, production build, auth tests, all configured Deno checks/tests including Series 4 group scoring, isolated PostgreSQL 17 jobs, local controlled iPhone-sized E2E at 390×844, and read-only public guest integration from the allowed IR origin.
- Branch preview workflow run **49229981996** (#1903): **success**. Its deployment job is configured to run only on manual dispatch from `main`; no PR preview or production deployment occurred.
- The iPhone assertion is against synthetic completed test data; the IR-origin integration is read-only. No owner-device iPhone acceptance was claimed.

## Release gate and domain status

- At report creation the fix is **not merged or deployed**. Live IR/ORG/XYZ therefore still show the old rendering.
- IR must be released first through the required R114 PREPARE, artifact verification, backup, DEPLOY and rollback-readiness controls. The prior Work 14 deployment records are historical and do not authorize reuse of an old artifact for this candidate.
- ORG uses a separate manual deployment workflow from `main`; XYZ release/configuration is a separate status to verify. No domain is to be deployed outside the approved release order and gates.
- Known historical R114 records reviewed: PREPARE run `49044119280`; DEPLOY run `49044354449`; those belong to an earlier release and are not this candidate's gate evidence.
- **Outstanding:** complete the current candidate's R114 workflow, preserve its approvals, confirm the exact artifact and backup/rollback controls, then verify IR, ORG and XYZ live parity. Update this report with run IDs, release SHA and results only after each action is observed. If a security gate or permitted release action is unavailable, stop at that exact gate and document the blocker.

## Change record

| Item | Status |
|---|---|
| Production tournament results changed | No |
| Database/schema migration | No |
| Match rules or standings/qualification logic changed | No |
| Rewards club changed | No |
| Candidate source/test/doc PR | Open, awaiting merge and gated release |
| Live deployment | Pending R114 |
