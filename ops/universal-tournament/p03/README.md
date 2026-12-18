# P03 group storage review candidate

The PostgreSQL adapter runs on a trusted server connection. Pass an actor
verified by the server, with an authenticated JWT subject. The candidate uses
the existing scoped manager permission check. Owner tie decisions also check
the owner role. The current review configuration expects a trusted connection
as the PostgreSQL `postgres` role. Deployment would need an approved server
binding for that connection and validated Production schema parity.

A tournament row lock serializes scheduling, result updates and group
confirmation. Current match results live in `matches` and aggregate standing
fields live in `tournament_results`. Private tables contain phase metadata and
append-only decision/prior-result history. The guard keeps existing browser
writes available for events without a P03 stage.

A confirmed correction requires an expected stage version and reason. If it
changes an ordered qualification slot while an official knockout draw exists,
P03 rejects the transaction. P04 can provide a finer dependency rule. Existing
tie decisions and playoffs freeze corrections to their source group pending a
separate reviewed procedure. The extra-match path supports two-person ties.
Ties involving more participants require an authorized decision with evidence
under the owner-review policy.

For local verification, use a temporary PostgreSQL 17 cluster with TCP
disabled and a Unix socket under `/tmp`. Create a database called
`p03_fixture` owned by `postgres`. Load the P02 bootstrap and review candidate,
then load `tests/p03-storage-test.sql` as a synthetic fixture with
`session_replication_role=replica`. Restore `session_replication_role=origin`
before loading this candidate and running `tests/p03-storage-guards.sql`. Run
`tests/p03-postgres-adapter.test.ts` with Deno and point `P03_PG_SOCKET` at
the temporary socket directory on port 55432. The fixture plays, confirms and
corrects matches through the adapter and checks concurrent writes and scoped
access.
