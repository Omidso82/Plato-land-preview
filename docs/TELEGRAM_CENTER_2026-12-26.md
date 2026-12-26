# PLATO LAND — Central Telegram reports — 2026-12-26 — v1.0 candidate

## Owner decision
Unify all shareable panel announcements in one owner-only Telegram center. Use the existing main channel and test group, report previews, explicit confirmation, accurate official data and name + Plato ID where relevant. IR only; no cost, no actual message for testing, no changes to game/club records, scanner ingestion, or existing publication and prediction rules.

## Candidate scope
- A responsive Persian RTL owner dashboard with report-type navigation, selection, preview by message part, copy, explicit destinations, confirm, and delivery history.
- The existing P06 official tournament reports (overview/roster/seeding, group and knockout schedules, standings, results, bracket) are embedded without public-publication write controls; the separate event publication page is unmodified in purpose.
- New registration/info, published prediction opening/results, active-ID day report, club aggregate daily activity and rewards, public news reports. News can include only a same-origin public image link, not a raw file attachment.
- Prior legacy Series 3/4 and active-ID workflows remain available. Existing scanner forwarding and point award flows are not replaced or triggered.
- The new private SQL ledger uses a fixed digest, report scope, message part and destination; confirmed/unconfirmed records cannot be automatically retried. History consolidates the previous P06, Series 3/4 and scanner delivery lanes; old send safeguards remain unchanged.
- New fixed SQL owner-only projection explicitly excludes emails, private answers, club balances and costs, drafts, private raw data. No new external routes or credentials. It is routed through the existing owner-only tournament-announcements endpoint. Prediction reports read the existing public prediction projection with no participant identity. A hidden leaderboard is not shared. Final rankings are not described as verified prize payments.

## Acceptance and deployment
Local unit/server-mock tests execute without real Telegram. The dedicated PR CI checks PostgreSQL isolation/policies in a disposable database, front-end type/build, Deno compilation. Verify actual CI results before merge. Mobile owner visual acceptance and live read-only owner preview remain necessary. A new isolated DDL migration and the engine function update must be explicitly approved and released with backup, current IR release binding and rollback through the existing release path. Never send a real test without owner confirmation. No new staging or other domains.
