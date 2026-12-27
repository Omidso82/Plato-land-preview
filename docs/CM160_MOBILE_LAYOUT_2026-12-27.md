# CM160 — Consistent mobile navigation and title spacing

Date: 2026-12-27 · Owner approved · IR only

## Scope
Owner screenshots showed the internal header on the opposite side to the shared public header, a profile title touching its return link, and a cramped club management heading. At widths up to 680px the internal header uses the public layout convention: brand left, bell, account and menu toward the right. The authorized owner/manager entry is available within the menu; desktop controls remain. The profile return link and title have an explicit 18px separation; shared public back rows use 18px separation. Club management has its own full-width title row followed by status and refresh on mobile. No role, database, tournament, club ledger, avatar, R2, DNS, Telegram or authentication changes.

## Verification
The candidate workflow runs typecheck, build, auth-state tests, and Chromium/WebKit tests with isolated fixtures at 320, 390 and 430px. It checks header order, no header overlap/clipping, authorized and denied management navigation, profile spacing, and club title/action layout. No production writes. Final release outcome must be recorded with the actual R114 receipts and exact merged SHA; mobile owner visual acceptance remains separate.
