# PLATO LAND Work 15 — R01 Results Display Fix

**Task ID:** PLATO-S4-RESULTS-DISPLAY-20261214  
**Date:** 2026-12-14  
**Scope:** Public Series 4 group match result rendering, days 1–2.  
**Production project:** Supabase `dfrppbapaaydbjeflozw` (read-only audit only).

## Baseline and diagnosis

- Repository: `Omidso82/Plato-land-preview`
- Main baseline reviewed: `b8be1ab05b0729c78e895ade58d3cf4e75d06628`
- The live IR, ORG and XYZ `/series4/` pages showed the same cards.
- Root cause: the page is RTL, but the result pair lacked LTR isolation. Player A is laid out on the right, Player B on the left. The browser's bidi presentation made the adjacent score appear associated with the opposite player.
- Stored records retain A/B scores correctly. The existing standings calculator pairs `score_a` with A and `score_b` with B; the production qualification RPC also consumes A/B directly. No ranking or qualification defect was found.
- Current-player-ID projection can display current aliases for historical IDs; that existing projection was not changed.

## Production record audit (read-only)

A fresh SELECT from `public.plato_land_series4_group_match_results` for 2026-12-12 and 2026-12-13 returned 32 completed rows, 16 per day. Each match ID, participant order, and A/B score was compared against the public cards. No Production result was edited. `S4-E-4` is version 3; the other 31 records are version 2.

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
- PR #449: https://github.com/Omidso82/Plato-land-preview/pull/449
- Exact source change: `src/Series4PublicDashboard.tsx` isolates the score pair with `dir="ltr"`, visually emits B:A so the physical left score matches left-hand Player B, and provides an accessible label associating each player with their score.
- Regression change: `tests/series4-iphone-local-e2e.mjs` checks the completed synthetic fixture's B:A visual order, LTR direction, Player A on the right, and accessible A/B association at 390×844.
- Documentation: this report.
- No tournament rule, stored result, ranking/qualification calculation, rewards club, database schema, or migration was changed.
- Source commit: `e7c16b0aa9093755274d432c00d6336adf44c3be`
- Test commit before report: `60bb2dc5f4f9ee43f0ad9dd0657bd2f4ceeb18de`
- Current PR head after report: `8285fb4fe7c57309932ea58aebfdd8ece4c49b6f`

## Verification

- Build and typecheck run **49230548674** (#2176) for the current PR head: **success**.
- Passed: npm ci, TypeScript, production build, auth checks, configured Deno checks/tests including Series 4 group scoring, isolated PostgreSQL 17 jobs, local controlled iPhone-sized E2E at 390×844, and read-only public guest integration from the allowed IR origin.
- Preview workflow run **49230548770** (#1904): **success**. Deployment is configured for manual dispatch from `main`; no PR preview or production deployment occurred.
- iPhone assertions use synthetic completed data; the IR-origin integration is read-only. No owner-device acceptance is claimed.

## R114 release gate and domains

- **No merge or live release has occurred.** IR, ORG and XYZ still show the old rendering.
- The private IR Operations repo's current `.github/workflows/ir-permanent-release.yml` requires owner-opened PREPARE/DEPLOY issues. Its pinned gate script `scripts/ir-permanent-release.py` has an exact candidate allowlist. It currently pins **R15 to PR #446**, head `dd681e5a6c9e6c39bdbaa6732c882eb356ff4950`, with only three auth files. It does not recognize PR #449 or this result-display file set. The current candidate therefore cannot pass R114 as-is.
- Historical R114 PREPARE `49044119280` and DEPLOY `49044354449` are from an earlier release and cannot authorize this candidate.
- ORG deployment is a separate manual workflow from `main`; XYZ release/configuration is a separate status to verify. None was run.
- I did not loosen or bypass the gate, change its allowlist, merge unrecognized code, or start deployment. Expanding R114 correctly requires an exact new candidate pin and negative/positive self-tests to be reviewed and merged in the private Operations repo before this candidate can enter PREPARE. That gate change is outside the current app PR.

## Change record

| Item | Status |
|---|---|
| Production tournament results changed | No |
| Database/schema migration | No |
| Match rules or standings/qualification logic changed | No |
| Rewards club changed | No |
| App source/test/report PR #449 | Open; CI successful |
| R114 current candidate PREPARE/DEPLOY | Blocked: PR #449 is not allowlisted |
| Live deployment across IR/ORG/XYZ | Pending; all remain on prior rendering |
