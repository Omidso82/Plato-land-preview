# R124 — Admin Challenge: overnight results
Decision approved by owner, 2026-12-29 (Europe/Copenhagen). Challenge days are Asia/Tehran.
Base: R123 merged source 04b28980b245f48e953ef32f910fb162203746e4. R123 direct finalization and existing reward rules remain unchanged.

- New spins reset at Tehran midnight, independently of yesterday's games. Reserved games that were not started expire at midnight. The assigned admin must record Start before midnight.
- A match started during its original Tehran day may be completed and finalized by the assigned admin or authorized results operator until (exclusive) 02:00 the following day. It retains the original event, points and streak date. No member confirmation.
- After 02:00 only the owner may resolve an eligible expired, genuinely started game, with a recorded reason. Existing final results cannot be overwritten. Previously determined monthly awards and conflicting existing milestone entitlements prevent automatic recovery rather than silently altering rewards. No automatic purchases or payout.
- Server uses existing advisory lock, role checks and point posting. Private helpers inaccessible to client roles. No schema or business data rewrite. Existing R123 legacy submitted/disputed owner resolution remains.
- UI shows prior-day grace cards, cutoff instructions, delegated date navigation and an owner-only late resolution form.
- Verification: full existing R123 fixture first, then isolated R124 SQL boundary/permission/idempotency/rollback tests; loopback UI coverage at 320/390/768/1280px. Tests pending until exact candidate CI is verified.
- Release: IR ONLY, R123 release must be completed and confirmed first; R114 exact binding, fresh encrypted SEC015 backup and rollback, then gated deployment. R123 one-time backup cap permission does not apply to R124. No new costs.
- Rollback script restores R123 functions; no settled result, wallet transaction or entitlement is deleted.
