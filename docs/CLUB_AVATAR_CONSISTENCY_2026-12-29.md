# Club avatar consistency — 2026-12-29 · v1.0 candidate
Owner approved correction following Issue #38 live audit. Existing authorization: signed-in member thumbnail for available IR photos only, legacy R2 originals owner-only, no publication of originals. No DB, API, server, rewards, tournament or access policy change.

## Scope
- Render the same protected thumbnail in directory search and detail; fixed square circular geometry, centered cover, no intrinsic-grid stretch. Account preview gets explicit centered cover and nonshrinking geometry.
- Lazy directory thumbnails, at most three active jobs, no persistent cache; clean up on unmount, current image re-requested when revisiting. Retry once on transient network/server errors; no retry on missing or denied objects; preserve placeholder. IR origin and existing bearer required, JPEG MIME and 500 KiB validation retained. No raw image URL or original exposed.
- Browser fixture intercepts IR origin without accessing production. Covers portrait, landscape, square, retry, missing reference, no photo, profile re-opening, responsive widths 320/390/1366; existing club regression retained.
- Source baseline R125 ad93e9636191182609292eba865e26da93f579e1. Candidate only, release subject to CI, exact R114 binding, verified live baseline, preparation/backup/rollback and production smoke. No new spend or staging.
