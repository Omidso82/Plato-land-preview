# CM139 — Scanner source layout and test-image cleanup (2026-12-25)

Owner requested two distinct source options, removal of test scanner images and a report of test daily activity awards. IR only. No tournament data, wallet transactions, scoring rules, Telegram destinations, user privileges expansion, new services or cost.

Read-only production baseline: 9 scanner uploads / 9 Storage objects, 8 approved reviews, 5 processed scanner receipts, 4 report versions, zero active OCR jobs; 4 positive daily activity events for 3 member IDs, 40 points in total. Awards are not reversed by this task. The image-delete RPC previously hard-deleted review/upload rows, conflicting with scanner receipt foreign keys. Owner archive navigation also depended on stale subview state.

Change: responsive RTL source radio cards; direct archive navigation; explicit individual image deletion and owner-only bulk action across all scanner uploads. Physical file deletion uses Storage API; successful absence is verified before marking the original DB row as deleted. Retain immutable review, OCR, receipt, report and points history. Restrictive read/insert policy, no client hard-delete, safe existing permissions. Deleted scans excluded from live archive/current report and new review intake. No automatic Telegram message or award reversal.

Release validation and real cleanup must be reported separately; this document records the proposed change and baseline, not a claim that deployment or deletion occurred.
