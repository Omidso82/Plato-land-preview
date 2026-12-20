# CM101 — Permanent player bank candidate — 2026-12-20

Scope: existing owner-only bank; no actual tournament/registration/match/Rewards writes; legacy source feed preserved; no automatic registration trigger. SQL remains a proposed script, not an installed migration. Installation and UI deployment must be coordinated; UI expects new RPC.

Read-only production evidence: 67 current engine registration rows (66 approved, 1 rejected), 13 normalized aliases absent from legacy bank, 23 completed Mench results. An exact-source SELECT projection had 13 resolvable match rows with existing aliases; substituting ephemeral UUIDs for the missing normalized aliases in a read-only CTE produced 23 completed rows with 23 distinct match keys. No real data exported; no actual backfill or write. Expected current unique player total 131 and match total 373 if the legacy snapshot (118/350) has not changed.

Candidate behavior:
- Existing registry identities are reused by current and historical Plato ID; event is keyed by tournament UUID, avoiding title/series collisions.
- Owner-only sync is automatic on owner bank open/refresh and idempotent on unchanged entries; does not run in background while bank is closed. Source absence/replacement retains old entry and exposes status rather than deleting history. No registration write-path triggers.
- Game and event catalog dynamically adds engine games and events. Explicit legacy-linked tournament excluded to prevent double accounting. Individual canonical group match and knockout results are read through a single live feed, not stored twice. Group rows only with group or qualification-playoff markers. Individual winners from canonical winner fields, without reinterpreting game-specific scores.
- Team member registration history is captured; team-only results are not entered as individual wins/losses. Future team leg result semantics need explicit acceptance coverage; existing legacy Friday team result logic preserved.
- Current UI hides stale totals on sync failure. Existing owner JWT and bank RLS preserved; new public RPC explicitly checks role; no authenticated direct writes opened. Service role may execute match helper for unchanged view privilege but owner predicate filters engine rows.

Not performed: actual candidate SQL installation, local SQL integration test (PostgreSQL/PGlite runtime not available in current runner), full TS/Build, CI dispatch, preview/staging, Production modification or release. Candidate commits deliberately use skip-ci until central confirms allowance.

Before merge/release: review exact SQL against current main schema; run focused isolated test for prior alias reuse, repeated sync idempotency, registration approval/rejection/reserve/withdrawal, team replacement, legacy link behavior, owner vs other JWT and distinct match IDs; check future team match result handling; use existing SEC015 + R114. Promote proposed SQL into a versioned migration via existing approved mechanism, install before deploying UI, verify owner bank totals and per-event player histories read-only, no ORG/XYZ or additional cost. No background sync is claimed and this is not final acceptance.
