# CM150 — per-tournament prediction prizes and scoring (2026-12-26)
Owner requirement: every tournament must have independent owner-editable prizes, scoring and conditions, without recurring development. No actual prize amount or score value is approved by this request. All new values start at zero/no prize; explicitly configure before publishing. This design does not touch club balances, main tournament prizes, registration, results or existing prediction responses. No automatic financial transfer or prize delivery.

## Implementation
- Independent versioned settings keyed by tournament ID, owner-only write, public read only with published questions.
- Correct winner / exact score / champion / custom points; optional fixture-level score and winner overrides; rank-based prizes with quantity and unit, minimum correct-answer percentage, supplementary conditions, and owner choice of tie handling and public leaderboard visibility.
- Settings locked after first prediction publication; stale revisions rejected; batch publication preview incorporates the revision. Existing events without settings remain no-prize.
- Automatic standings use closed questions and official publication results plus recorded custom keys. Missing answers count against the correctness threshold; unresolved questions excluded until resolved. Equal points share competition rank; prize fulfillment, tie resolution or allocation remain subject to owner approval. Final standings require completed tournament and every published question resolved.
- Public leaderboard opt-in; otherwise only own row; owner can see standings. No email, raw answer, account UUID, or automatic club credit.
- Existing CM149 schedule preserved; mobile-first RTL layout. Tests: handler, isolated PG17, actual React/CSS in Chromium/WebKit. Results tracked on PR and release evidence.
- Release target: IR only, exact R114 binding, no new hosting or cost.
