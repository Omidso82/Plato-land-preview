# PLATO LAND – Admin Challenge – v0.1 candidate – 2026-12-28

Status: implementation candidate, not deployed or active. Baseline main 605199b5da09b1bd0c3a76e8d74c0a70290b7015 (preserves the latest closed-ballot updates). IR only.

## Rules and owner decisions
- Member with active verified club identity: one daily free spin; optional second spin costs 2 available points and releases the previous reservation only when a distinct eligible admin is reserved. The lock and debit are atomic. No further spin after the match starts; no automatic replacement.
- Admins: owner assigns unique numbered slots, selectable specialties with independent rules and configurable daily capacity (default 10). Random eligible admin and game selected at server. Full admin removed from wheel. Coordination is directly between players within the Tehran calendar day.
- Confirmed win: member +5, loss 0. Admin point policy has two separately selectable modes: +5 for every confirmed win or +5 only for a win of the first official match of the day. Owner must select before enabling. For admin streak the first surviving reservation of each day is the official match; the other games are counted in leaderboard.
- Consecutive wins: bronze at 3 days (1 pip), silver at 5 days (additional 1 pip), gold at 7 days (additional 3 pip = total 5). A miss/loss resets streak, already earned points and badges stay. After 7, a new cycle begins. Pending evidence is processed in chronological order. Owner can resolve disputes / void unresolved matches with recorded reason. Late confirmation is possible; new results must be submitted on the match day.
- Monthly admin ranking: wins, losses, completion rate and best recorded streak. Monthly prize starts at zero (no prize configured); owner selects tied winner after month ends, with reason. No auto transfer, purchase or external payment. Pips represented as manually fulfilled entitlements; no DKK amount is assumed; existing club budget must be reviewed before manual fulfillment (automatic budget accounting not connected in this candidate).
- Owner can pause the wheel without changing club mode. All settings and results access through authenticated RPCs. Existing club emergency stop blocks new point mutations. No private emails or wallet balances in Telegram reports.
- Telegram: daily settled results and current Persian month admin ranking use existing owner-only preview, selected destination, digest-bound explicit approval and delivery history.
- No live data or users are seeded. Existing club ledger remains authoritative; no separate wallet. No production deploy or migration has been performed.

## Validation / release gate
- PostgreSQL fixture uses synthetic users, exercises roles, capacity, reroll and idempotency, confirmation, award, streaks and Telegram projection. GitHub CI executes fixture, typecheck and build. Results are to be read from CI, not presumed.
- Prior to IR release: verify baseline and live migration/rollback and exact artifact/operations binding (R114/R117), mobile interaction, existing club history, role boundary, and Telegram report preview; protect previous production data.
- Retain the five challenge tables and immutable wallet history on rollback; first pause via authorized owner, roll back frontend/API artifact if required. Do not delete settled transactions or prizes.
