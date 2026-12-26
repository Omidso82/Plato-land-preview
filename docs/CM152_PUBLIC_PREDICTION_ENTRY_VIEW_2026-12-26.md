# CM152 — public prediction entry-first view (2026-12-26)
Owner approved removing the management-like dashboard from the public prediction page across tournaments. Screenshot: single football champion question, five status buttons including three zeros, 4 scoring categories, 50 pip prize, empty ranking card and duplicated champion headings before candidate selection.

## Scope
- Public: compact prize (exact configured amount/unit/rank), conditions accessible in collapsed disclosure; do not hide real eligibility or tie policy.
- Just one logical question status: no filter bar; multiple distinct statuses: non-empty, mutually exclusive filters, fall back to all if a selected category becomes empty.
- One section: no redundant tab or repeated title; multiple sections retain navigation. Display name/Plato ID, valid deadline, active response form, saved answer and official result.
- No global scoring grid or empty ranking card; relevant question points for multi-question contests; rankings/personal score only when at least one question is resolved and actual rows exist, after entry list. Existing public leaderboard visibility respected.
- Owner workspace, reward calculations/configuration, question publication, submissions, dates, identities, permissions and data untouched. No database/edge changes; only IR frontend.
- Tests: real React and production CSS at 320/375/390/430/1280 in Chromium and WebKit: existing manager, 97-question workflow, single champion with 50 pip prize, no empty controls, multi-status filtering, search/answer persistence, guest, evaluated results. CI and IR release evidence to be recorded on PR.
