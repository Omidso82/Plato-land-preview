# Balanced wheel random selection — 2027-01-01 — candidate v1.0

Owner approved the anti-repeat, balanced workload proposal; IR only. Audit at 23:38 Tehran on 11 Dey 1405: 182 assignments, 68 members, 11 configured/eligible admins, 17 game types, 50 assignments today (47 current valid reservations/results). Owner slot 7 had two settled matches. Across 95 adjacent calendar-day visible assignments, 9 repeated the administrator, 6 repeated game, and 4 repeated both. Repeated paid spins: 13, same admin 0, same game 1. Sample is descriptive, not proof of biased PRNG. Live selection used ORDER BY random() separately for admin and game, with no history or balancing.

## Approved behavior
- Prioritize a different game from the current reservation for a paid reroll; the existing strict distinct-admin requirement remains.
- Prefer a different admin from the last previous visible assignment, then a different game. Void/replaced assignments are ignored; expired previously displayed assignments count for variety. If there is a gap, use latest earlier assignment rather than forgetting history.
- If the ideal pair is unavailable, choose from the best feasible tier, allowing repeat only as needed. Free spin allowed whenever capacity exists.
- Select an admin, not an admin/game pair; weight each candidate by squared remaining capacity fraction (a nonzero probability for every candidate in best tier); choose their game uniformly from feasible best-tier games. This is intentionally not equal-probability random selection; lower utilization gets higher odds.
- Database-authoritative, in existing serialized transaction. No new table, grants, or external access. Existing role checks, idempotency, 2-point debit, daily limits, capacity, start/results cutoff, awards, streaks and prizes are unchanged. Existing reservations/history are not rewritten.
- Rules UI discloses preference and fallback. Reroll text does not promise a distinct game when unavailable.

## Verification and release
Exact previous production function body retained in rollback. Fixture checks variety/fallback/capacity, reroll accounting/idempotency and privilege boundaries, unchanged rows/ledger, and deterministic-seed statistical sampling of equal utilization (1 vs 3 games) and 9/10 vs 0/10 utilization. Test transaction uses synthetic data only. Do not execute live spins during validation. No Production application until fresh encrypted SEC015 backup verified, isolated SQL test passes, safe IR-only release binding/rollback ready, and concurrent release reconciled. Record production migration verification and release receipts separately. Status: candidate, not applied.
