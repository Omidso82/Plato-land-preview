# PLATO LAND – Player ID change

**Version:** 1.0  
**Date:** 3 December 2026  
**Transfer code:** `PLATO-PLAYER-ID-CHANGE-20261203`  
**Scope:** Temporary Projects player bank in the owner panel at `/series2-slides-manager/`. The Main Website database and identity records are outside this change.

## Approved identity changes

| Previous Plato ID | Current Plato ID | Internal player UUID |
| --- | --- | --- |
| `lleiila` | `LEiL4` | Preserved from the existing player record |
| `0Sahraa0` | `Shey60` | Preserved from the existing player record |

## Live baseline checked before migration

The operational Supabase project is `dfrppbapaaydbjeflozw`. The separate preview project was not used. The existing player-bank counts were 114 players, 202 registration entries, 272 match-feed rows, and 4 central suspension records. Both current IDs were present in the player bank; neither new ID was already assigned. No suspension record used either player ID. The registration source records were left unchanged.

The repository was checked on `main` at the current project version. The earlier player-bank PR #339 is already merged. The previous bank-upgrade note was stale about its merge status, so this change extends the live implementation instead of reapplying that work.

## Implementation

- Added a permanent ID-history table keyed to the existing internal player UUID. Every current ID is backfilled as a searchable alias; previous IDs remain attached to the same player.
- Added an append-only ID-change log and an owner-only database function to change the current ID. Duplicate IDs, including case-insensitive duplicates, are rejected by database constraints.
- Updated registration synchronization to resolve either current or previous IDs to the same internal UUID.
- Updated player-bank search and the player-file UI to search current and previous IDs, display ID history, and let an authorized owner change the current ID.
- Updated match, team-result, and suspension-history lookups to resolve through the ID history. Existing registration, match, result, and suspension source rows are not rewritten.
- Applied the two approved changes while preserving their existing internal player UUIDs.

## Verification

- Local PGlite checks passed for ID alias lookup, stable UUIDs, existing match lookup, suspension history lookup, duplicate prevention, access control, and the rest of the player-bank event-registry fixture.
- `npm run typecheck` passed.
- `npm run build` passed. Vite reported the existing large JavaScript chunk warning.
- The production migration is additive apart from updating the two current IDs in the player-bank registry; it does not edit registration or result source rows.

## Release record

**Status at version 1.0:** Implementation and local validation complete. Production migration, merge, deployed-page check, and post-migration counts are recorded below when completed.

- Production migration: pending
- GitHub PR / merge: pending
- Site deployment: pending
- Post-migration verification: pending
- Remaining issues: none identified in local checks
