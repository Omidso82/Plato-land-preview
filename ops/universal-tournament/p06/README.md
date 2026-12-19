# P06 publication review candidate

The public site and the owner Telegram center read the same sanitized P01
projection. The owner selects the sections to publish. A published version is
immutable until republished or revoked. The source remains P03/P04 and the
existing official match records. Public teams use display names and optional
member names only. Account IDs, registration IDs, Plato IDs, reasons, locked
rosters and audit records stay out of public documents.

The same current tournament visibility check applies to list, detail, preview
and delivery. Turning off public bracket visibility removes published knockout
data from all of those paths. The review SQL excludes opted-in events from the
legacy public bracket RPCs and restricts raw reads while retaining existing
permissions for legacy events. Scoped administrative and own-registration
reads remain subject to the existing permissive policies.

The owner center calculates an exact preview from that public version. A
configured delivery transport requires the current preview key, explicit
confirmation and a message part number. Delivery reservations are unique for
a version/template/part. An ambiguous attempt is recorded for review. The
isolated server has no real Telegram transport configuration. The verification
test injects an in-process recorder.

SQL stays outside the migration directory. To review locally, build with
`VITE_P06_PUBLICATION=true`, the P05 flag and local Auth variables. Run
`tests/p06-publication-db.py` against a disposable PostgreSQL 17 Unix socket
as described in P05. For browser fixtures set `P06_BROWSER_FIXTURE=true` before
starting the database runner and run `tests/p06-publication-browser.py` with
Playwright and Chromium.
