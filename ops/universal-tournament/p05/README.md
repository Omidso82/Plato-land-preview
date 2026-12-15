# P05 isolated adaptive tournament administration

This candidate extends P02 owner activation and scoped permissions, the P03
group transaction, and the P04 official knockout writer. The web entry uses
the existing Supabase session and sends its bearer token to a same-origin API.
The server verifies the token through Auth. The database adapter uses the
verified subject and checks tournament-scoped permissions. SQL is kept here
for review. The feature entry is gated by VITE_P05_ADAPTIVE_ADMIN, which is unset
in the standard build. The supplied server requires loopback Auth, a Unix
socket with database TCP disabled, and an isolated database name.

## Teams

P01 already models two entrants per fixture. P02 already validates the captain,
every roster member, slot limits and FIFO reserve promotion. P03 stores stable
captain references for sanctioned team entries and groups by entry. P04 uses
registration IDs for knockout entries. P05 displays team names from the
registration and retains the underlying member rows.

New team events require an explicit team policy and size in the rules. Shared
matches use the tournament score rule directly. Member matrix matches require
every eligible pairing exactly once. The configured aggregate is total scores
or wins. Component scores are stored alongside the official result and
retained through correction history. Team substitution uses the existing
reserve review. Member substitution is an explicit owner-only policy before
roster lock, with central eligibility checks, duplicate checks and an audit
record. The captain and locked historical roster stay fixed. Public display
and member awards are future phase work.

## Checks

Build with local Supabase variables and VITE_P05_ADAPTIVE_ADMIN=true for the
isolated browser. With a disposable PostgreSQL 17 Unix socket in /tmp on port
55432 and TCP disabled, use `P05_PG_SOCKET=/tmp/socket python tests/p05-admin-db.py`.
This requires Python psycopg and Deno. The test runner creates, verifies and
drops its own database. For browser verification set P05_BROWSER_FIXTURE=true
on the runner, then run `python tests/p05-admin-browser.py` with Playwright and
Chromium. The browser fixture uses synthetic sessions over loopback.
