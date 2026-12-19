# P04 knockout storage review candidate

The adapter extends the existing TypeScript bracket planner and uses the
existing JSON draw and knockout result history. Old bracket readers retain
their draw shape. The P04 fields capture the rules version, confirmed group
revision, ordered list of qualifying registration IDs, and result decision.
No extra table is used for current scores or winners.

Bind the adapter to a trusted server database connection and a Supabase client
carrying the request's verified session. The adapter calls Auth getUser and
uses the existing results permission inside the transaction. It locks the
tournament before the draw, the same tournament lock used by the P03 result
writer. The group uses confirmed qualifying slots. A score-only group
correction with the same qualifying order can coexist with the draw. P03
rejects a correction that changes the ordered slots when an official draw
exists, and the knockout writer also checks the pinned list.

The legacy knockout RPCs still serve events outside the opt-in configuration.
The database trigger prevents those writers from creating opted-in draws or
editing/deleting a versioned draw. P04 does not provide a reset for a
versioned draw. The P02 activation RPC still permits only official backgammon.
The Mench and football cases use synthetic data. Live endpoint wiring and
application of this candidate are separate from the review draft.

For the database test, start a disposable PostgreSQL 17 cluster on port 55432
with TCP disabled, a Unix socket under /tmp, and a local postgres role. With
Deno and Python psycopg available, run
`P04_PG_SOCKET=/tmp/path python tests/p04-knockout-db.py`. The runner creates and
drops its own fixture database and loads the historical definitions there to
exercise the legacy RPCs alongside this candidate.
