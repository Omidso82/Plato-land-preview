# R123 — Admin-only challenge finalization
Owner decision: 2026-12-29, coordination issue #44 in Omidso82/plato-land-platform, comment 8197447950.

- Member spins (existing optional paid reroll remains), sees assigned admin/game/rules and coordinates play with that admin; no member start, result, confirm or dispute controls.
- Assigned admin may start and finalize today's reserved/started/legacy-submitted match. Delegated authorized result operator may finalize the same states but never own member result. Explicit same-day restriction and existing club emergency stop are retained.
- The submission updates the score, settles existing rewards/streaks atomically and audits the actor under existing lock. Existing settled matches remain immutable; existing disputed and older pending matches remain owner-only. No migration backfill or automatic awards; no changes to reward rates, grants or other systems.
- UI shows result immediately after refresh. In-app contact prompt only; no external notification.
- Rollback restores previous RPC definitions without undoing settled results or points. Release requires fresh SEC015 backup and exact R114 binding, IR ONLY. No new cost or staging.
- Isolated SQL/browser coverage: assigned and delegated finalization, old pending, denial of member result actions, duplicate/unauthorized results, unchanged points and representative mobile widths. CI and production release status must be recorded separately in coordination issue.
