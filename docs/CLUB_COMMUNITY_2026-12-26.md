# PLATO LAND — CM154 — Club community
Version 0.1 candidate · 2026-12-26 · IR only

## Confirmed owner decisions
- Member enters the invited friend's Plato ID, owner verifies that the invitation to the actual Plato Land group happened and approves/rejects.
- Seven distinct consecutive verified daily-activity dates and at least 70 actual daily activity points earned by the invited member; a missing day breaks the streak. Award exactly 80 points once to the referrer.
- Authenticated users can search active verified club members by name/Plato ID and open their photo, Plato ID, club points, source categories and official tournament honors. Never expose email, credentials, private transactions, rewards purchases, owner notes or contact information.
- Existing club scoring, competition results, records and activity ingest are unchanged.

## Implementation choices requiring validation
- New referrals only: claim submitted before the qualifying activity; existing member already awarded daily activity before claim is not eligible. Pending claims can be submitted prior to the invited friend joining the club; approval needs a verified linked account. Tehran activity dates count; granting can occur on day seven when the trusted daily credit posts. Duplicate normalized Plato IDs and duplicate invited member IDs are blocked after approval, even if another claim is pending. No retroactive rewards.
- Display net lifetime earned (includes approved deductions), not private available/reserved/spent balances. Aggregated source categories only; no individual transaction notes. Honors use verified completed official individual event podiums and canonical legacy results, including the completed Series 3 published final/third-place rows and Series 4 public final/third-place results tied to their current saved score versions. Exact normalized Plato ID match; prior Series 1/2 and team coverage need validation before release.
- Local IR avatar derivative limited to 256px JPEG, stripped metadata, no-store, logged-in verified account, current member image only. Own-image and owner-audit paths stay unchanged. Old R2 pictures are not migrated, in compliance with previous owner decision. They cannot be read using a different member's token under the current owner-only original endpoint. Before complete release, a scoped same-origin authorized derivative path for legacy R2 must be reviewed/tested; unavailable images render fallback. No public bucket or original object access.
- Original avatar authorization metadata RPC exposes only a current canonical object key to confirmed site users; original object remains owner-only. Review whether service-scoped credential/broker can remove that metadata exposure before release.
- No referral award reversal is automated after an already credited referral; corrections need owner review, never silently delete ledger rows.
- New ledger source and owner audit records, no wallet writes except canonical idempotent post_delta.
- Complete activation requires verified pg_cron scheduling on the existing database, not a new service. Scheduling deliberately withheld in this migration. Candidate service file is not a live host change.
- User-facing photo disclosure updated. Review treatment of pre-existing uploads before activation.

## Verification
Read-only production: active verified member projection, daily rule 10/day 70/week, aggregate comparison of net ledger category sum vs wallet lifetime earned, synthetic SQL seven-day window tests. Local 8 avatar service tests pass; existing own-image behavior preserved.
CI: disposable PostgreSQL fixture, TypeScript/build, avatar tests. Full UI verification, historical honors coverage, legacy R2 derivative and actual IR production release gate pending.
No production data/schema, Nginx, R2 or live release changed. No new service costs or staging. Do not merge/deploy pending full review. Exact R114/SEC015 release, encrypted backups and rollback required.
