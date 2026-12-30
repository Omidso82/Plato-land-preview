# R132 — Shared read performance, IR only (2026-12-30)

## Owner-approved scope
Improve slow navigation and the site-user directory without changing accounts, database, rewards, tournament rules, infrastructure, production permissions or introducing costs.

## Verified baseline (read-only)
Reported interval 12:55–13:15 UTC: Supabase API origin time maxima — profiles 29.799 s, tournaments 24.903 s, notifications 29.910 s, role 16.207 s, auth user 9.999 s. User-list mean 883.4 ms, max 1985 ms. The direct SQL join EXPLAIN ANALYZE was about 1.7 ms; historical RPC mean 54.921 ms max 4211.776 ms. Origin timing is not mobile end-to-end timing and does not establish a single network root cause.

## Candidate
- Catalog and tournament lifecycle timer are route/section-scoped, with short in-memory freshness of the existing catalog; registration submit still verifies server state.
- Private owner list is not cached across routes or identities. Loading is not reported as zero accounts; bounded read, visible error, retry, cancellation on navigation. No private localStorage/public cache. Existing server role controls unchanged.
- Preserve existing ordered Auth/Profile/role resolution. A parallel role/profile experiment passed the new mocked browser test but the existing real SDK public-menu regression failed; the experiment was removed rather than weakening verification. Follow-up diagnostics found the pre-existing CM158 fixture omitted the new AdminChallenge JSON response shapes, causing a render crash in the synthetic page. Correct fixture shapes and origin-scoped storage initialization were provided; the existing owner/manager/player/error/guest assertions are unchanged.
- Notification component verifies the identity with getUser once per keyed account mount (previously twice), allows retry after an identity read error, shares it with the existing RLS-filtered query and realtime channel, coalesces in-flight requests and skips redundant opening refresh for up to 10 seconds. Writes still use existing authenticated server-side permissions, additionally scoped by user ID.
- No SQL, DB migrations or production data modifications.

## Acceptance checks
Unit: bounded reads, cancellation, failure, freshness, route routing. Browser: synthetic owner with real components, preserved profile-before-role order, no pre-profile access, no unrelated catalog and only one verified notification Auth request, correct count/loading/error/retry, cancellation on navigation, private data isolation on account changes. Existing build/typecheck and R114 exact candidate gates must pass. Production deployment, health verification and after-release latency observation recorded separately. No guaranteed network latency target until real-user data is measured.
