# PLATO LAND – Player ID change

**Version:** 1.2  
**Updated:** 3 December 2026  
**Transfer code:** `PLATO-PLAYER-ID-CHANGE-20261203`  
**Scope:** Temporary Projects player bank in the owner panel at `/series2-slides-manager/`. The Main Website database and identity records are outside this change.

## Approved identity changes

| Previous Plato ID | Current Plato ID | Internal player UUID |
| --- | --- | --- |
| `lleiila` | `LEiL4` | Preserved from the existing player record |
| `0Sahraa0` | `Shey60` | Preserved from the existing player record |

## Live baseline and post-migration state

The operational Supabase project is `dfrppbapaaydbjeflozw`. The separate preview project was not used. Before migration, the bank held 114 players, 202 registration entries, 272 match-feed rows, and 4 central suspension records. Both current IDs were present in the player bank; neither new ID was already assigned.

After migration, the same 114 players, 202 entries, 272 match rows, and 4 suspension records remain. The ID-history table has 116 rows (one initial ID per player plus the two new IDs), and the change log has 2 entries. Both current IDs resolve to the original internal UUIDs. The four source registration rows still contain their recorded historical IDs; no registration, match/result, or suspension source row was rewritten.

## Implementation

- Added a permanent ID-history table keyed to each existing player UUID. Previous IDs remain searchable and attached to the same player.
- Added an append-only ID-change log and an owner-only function to change the current ID. Database constraints reject an ID already linked to another player, including case-insensitive duplicates.
- Updated registration synchronization to resolve either current or previous IDs to the same internal UUID.
- Updated player-bank search and the player-file UI to search current and previous IDs, show the ID history, and let an authorized owner change the current ID.
- Updated match, team-result, and suspension-history lookups to resolve through the ID history. Original source rows remain unchanged.
- Applied the two approved changes while preserving their existing internal player UUIDs.
- Added indexes for the new foreign keys following the Supabase performance review.

## Migrations

Both migrations are applied to `dfrppbapaaydbjeflozw` and recorded in Supabase migration history:

1. `20261203155011_temporary_player_id_change.sql`
2. `20261203155125_temporary_player_id_change_fk_indexes.sql`

## Verification and release

- Local PGlite fixture checks passed for alias search, stable UUIDs, existing match lookup, suspension-history lookup, duplicate prevention, access control, and the existing player-bank/event-registry behaviors.
- `npm run typecheck` and `npm run build` passed locally. Vite reported the existing large JavaScript chunk warning.
- GitHub Actions passed on PR #405: temporary player-bank validation, build/typecheck, and PR build.
- PR #405 was merged to `main` as `d15ce3c13d7f6a4432f3cadfb1d711aa94b19fb0`.
- Production GitHub Pages deployment run 1656 completed successfully for that commit.
- The deployed owner-panel URL is reachable and shows the protected owner sign-in screen. I did not enter owner credentials; authenticated UI interaction was verified with the local PGlite tests and CI.
- Supabase security review found no new findings for the ID-history objects. Performance review found no remaining ID-history foreign-key index findings after adding the indexes.

## Remaining issues

No implementation or data-integrity issue was found. The owner-only interface requires a signed-in owner account to use the change form.

## Series 4 display correction (follow-up)

The saved registration and group-result rows retain the Plato ID entered at the time of registration. Series 4 owner-facing lists must display the player's current ID from the player bank while leaving those source records unchanged. A follow-up code change resolves the submitted ID through the alias history for the registration report, seeding/draw snapshots, and group schedule/results/standings. It changes display data in the application only; it does not rewrite registration, draw, or match-result source rows.

The follow-up passed local TypeScript typechecking. Its production release remains pending review and explicit release authorization.
