# PLATO LAND — Shared navigation resume (2027-01-01)

Owner approved: restore the current section for ordinary members, delegated admins and owners when returning to the site, reloading or refreshing data. Keep explicit home/back/logout actions and authorization checks authoritative. IR only, no database, score, reward, hosting or DNS changes.

## Implementation
- Shared, account-scoped, tab-local allowlisted navigation preferences and route-specific scroll snapshot; no passwords, tokens, private record payloads or free-text searches stored. Private filters/selected record IDs are runtime-memory only and purged across account transitions. No forced redirect from an explicitly opened home URL.
- Generic admin entry resumes a permitted last section; explicit section and dashboard-return links retain precedence. Tournament admin stores selected event/view in the existing URL parameters; public tournament tabs honor history navigation.
- Club member/manager tabs, challenge dialog/personal filters, owner challenge tabs/groups, delegated results filters/pages, introduction panels and player history use shared resume helpers. Current profile, role and permission validation, RPC/RLS, and explicit logout remain unchanged. After same-account role rechecks or completed club refreshes, restore scroll only if still on the same route and no new user gesture. No unsafe automatic resubmission or restoration of unsaved transaction forms.

## Acceptance and release
- Local node unit tests: 6/6 PASS; Python syntax check PASS. New loopback mobile Chromium/WebKit role-resume fixture; existing challenge fixtures updated to copy the shared dependencies. CI and real iPhone owner/member acceptance required before claiming complete release. The current R10 crown release is independent; do not deploy this candidate while the preceding exact R114 binding is pending. No bypass of R114/SEC015.
- Limits: browser tab storage is best-effort; deliberately closing the browser tab, disabling storage or explicitly opening the homepage is not an implicit authorization to redirect or recover private input. Some event-specific legacy controls retain their existing local-only state; no sensitive form restoration.

- First CI: static/build-stage checks and club/wheel fixtures passed; found a refresh-race in the new scroll test, an obsolete history-page reset assertion, and a pre-existing prize-counter fixture missing the pip RPC. New fixture waits for refresh restoration before verifying a persisted nonzero offset; history assertion now requires the same page; prize fixture supplies the real RPC shape. Re-run required on the updated candidate.

- Second CI: Chromium role resume, history retention, owner dashboard, club and grouped wheel cards passed. Existing public guest no-storage contract detected a single scroll metadata entry. Anonymous browsing now writes nothing to storage, with explicit account metadata purge after logout. Authenticated users retain account-scoped state. Added a unit regression check. All release gates still required.
