# Exact score predictions — v0.2 — 2026-11-29

Approved: optional exact winner and score prediction for a single linked match, alongside existing winner-only predictions. Existing one-entry-per-Plato-ID and manual prize draw workflow retained. Series 3 and 4 supported in proposed code. No database migration or production deployment authorized.

Branch: feature/temp-exact-score-predictions. Draft PR #372. Initial commit 937b164 passed existing build/typecheck and regression workflow; deployment skipped. Subsequent commits b4c062a, 42a9e90, fca9362, 7e70928 add closing/reopening guards and six dedicated helper tests. Latest CI results not yet verified.

Release gates: latest CI green; verify actual panel creation, valid and invalid submissions, duplicate ID rejection, exact scoring in both series, no-winner and tied draw cases, and legacy winner-only regression in isolated environment. Verify closed campaign visibility and actual score/player mappings. No live database writes for testing. Exact campaign editing currently disabled to protect entries; confirm acceptable workflow. Walkover/withdrawal policy remains undecided. Do not merge or publish until checks and explicit user approval.
