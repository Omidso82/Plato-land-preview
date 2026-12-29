# PLATO LAND — Admin Challenge R125 — 2026-12-29

Owner approved IR-only correction of the member reroll interface. R124 was the exact live baseline. Production read-only audit confirmed actual successful rerolls and corresponding 2-point debits; no new DB change is warranted.

## Decision and scope
- After first spin, show the second-spin control directly below the current opponent on member screens, even when ineligible, with a precise accessible reason: already used, started/result registered/expired, challenge closed, insufficient spendable balance or no alternative capacity.
- Confirm before spending 2 points and replacing the randomly selected opponent/game; cancellation must not call spin. Reset confirmation on refresh/session change. No third spin. Admin accounts remain excluded from the member wheel. Before any selection the daily free spin remains unchanged.
- Preserve the existing authoritative RPC, eligibility, capacity, scoring, rewards, late result rules, permissions, current results, balances and database. No migration or additional cost.

## Verification and release
- Browser fixture: 320/390/768/1280px; cancellation, successful second spin, disabled reason after use, zero/one/two points, no capacity, started/settled/expired/closed, admin exclusion, no overflow. Existing member/admin/operator and grace regression coverage remains.
- Existing source and exact R114 provenance gates are mandatory; IR only, production frontend backup/rollback controls retained, ORG/XYZ untouched. No real member spins or point transactions for testing.
- Final release evidence is recorded in private central tracker issue #44 after actual verification. Rollback: prior verified R124 IR artifact via guarded procedure (no data rollback necessary).
