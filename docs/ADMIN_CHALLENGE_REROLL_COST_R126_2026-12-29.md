# PLATO LAND – Admin Challenge R126 – 2026-12-29

Owner requested that the R125 second-spin label cannot be read as awarding two points. Screenshot showed the ambiguous text «چرخش مجدد گردونه · ۲ امتیاز».

## Exact update
- Member button (both available and disabled): «چرخش مجدد گردونه (هزینه: ۲ امتیاز)».
- Confirmation button: «تأیید و کسر ۲ امتیاز». Existing confirmation explains that two points are deducted and original opponent is replaced, and this is the last spin today.
- No logic, CSS, database, eligibility, rewards, balances, match records or permissions changes. IR only. No cost or new service.

## Acceptance
- Existing browser regression tests at 320/390/768/1280px updated to assert explicit cost and deduction; cancellation, successful second spin, disabled reasons, all other behavior preserved. No production spin or points spent for testing.
- Exact R114 release with frontend backup and rollback, preserve R125 as previous artifact. Final deployment evidence recorded in central private Issue #44; no database migration or database restore needed.
