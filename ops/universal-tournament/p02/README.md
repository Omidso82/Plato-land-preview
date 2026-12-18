# P02 database review candidate

The SQL here is outside `supabase/migrations` and is not part of a deployment
workflow. Promotion to a migration requires explicit selection of a unique
version after the production ledger is reconciled. Do not replay either
historical migration or repair the ledger based on timestamps alone.

## Read-only reconciliation

At the inspected production snapshot, the five stored function bodies from the
two `20261215030000` files matched the repository text:
`tournament_public_experience`, `plato_land_target_token`,
`plato_land_suspension_admin`, `plato_land_check_suspension` and
`plato_land_temp_player_suspension_history`. Both suspension target columns and
the named target constraint existed. The migration history returned no version
in the requested range. Production also has explicit `service_role` execute
privileges on the public experience and player suspension-history functions.
This establishes the presence of the inspected effects, but the ledger and
effective ACL baseline still need review before promotion.

The current general path calls the existing reserve trigger and uses the legacy
`player_bans` checks. That trigger and `private.is_banned` do not call the
central suspension function. The private registration gate calls the central
check; no stored caller by name was found in the inspected public/private
function bodies. Series 4 registration and waitlist promotion call the central
check directly. Existing paths are left in place for non-opted-in events.

## Versioned scoring policy

The default knockout score rule can be overridden for preliminary, ordinary
rounds, finals and third-place matches. A rule describes the score range,
winner minimum, loser maximum, draw allowance, winner decision method, and
no-show handling. Group rules also declare what to do when a tiebreak leaves a
qualification place unresolved. The TypeScript and SQL validators share
acceptance fixtures, including numeric JSON and stage overrides. These fields
describe future policy. P02 does not change match scoring.

## Candidate behavior and limits

- An owner explicitly pairs an empty draft backgammon tournament with one
  planned official series without a dedicated registration source. The private
  configuration pins the validated rules revision and rejects a second mapping.
- The existing registration and allocation paths remain authoritative. New
  guards cover the captain, all members, deferred roster integrity, duplicate
  identity, scoped review, FIFO promotion, rechecking eligibility at promotion,
  and a one-way owner roster lock. Capacity is one slot per entrant or team,
  consistent with the existing RPC. New roster checks apply only to opted-in
  events.
- For automatic promotion, an ineligible head retains its place. The first
  eligible reserve is promoted, or the slot stays open if none qualifies.
  Official start stops roster changes. The owner can still certify the roster.
  A contended review or registration can return SQLSTATE 55P03. Retry after
  the other transaction completes.
- No changes to legacy case records, identity normalization, group scoring or
  the tournament engine. Using a generic tournament as a source to *issue* a
  central suspension is outside P02; the official link here is used for
  eligibility checks. No opt-in UI or automatic activation is included.

With PostgreSQL 17 binaries and Python with psycopg available, run
`python tests/p02-registration-db.py /path/to/pg17/bin`. The test creates a
temporary Unix-socket-only cluster, loads a synthetic schema and the existing
reserve function, and removes the cluster when finished. Authorization and
central suspension dependencies are fixture doubles, so this is not a
full-schema integration or a production-compatibility certification.

## CM24: external legacy series identity

The production legacy series table is backgammon-only and globally unique by series number. Do not remove or widen its constraints. The separate private external-series identity is unique by (league_code, series_number), and the legacy link accepts exactly one FK path. Only an explicitly provisioned external series can be linked; no runtime write grant or automatic provisioning. Legacy Mench projection uses the external identity and existing explicit event allowlist. Modern registration for non-backgammon remains blocked by the old series/central-suspension contract; a separate approved discipline eligibility decision is required before that admission path may be enabled. Existing synthetic multi-game tests do not certify that production admission path.

## CM25: independent modern drafts, admission remains closed

An external planned series can now be paired with an empty modern draft via the existing owner API, including series 1 and 2. A dedicated owner-only projected catalogue exposes unused planned external identities without granting direct runtime table access. A database guard and the owner API prohibit publishing/opening external drafts until the discipline's admission/suspension policy is approved and implemented. The existing backgammon path and central suspension data/function are unchanged. This is draft support, not live registration readiness.

## CM26: owner-approved default for all future official games (2026-12-18)

The catalogue automatically supplies the minimum source series (1 for every new discipline, 3 for the unchanged historical backgammon path) and exactly two following series numbers. External identities accept registered catalogue games rather than a fixed Mench/football list; one canonical official league per game prevents duplicate discipline identities. Unknown games and invalid/overflowing source numbers fail closed. No grant to the policy helper, direct table access, or automatic live activation is added.

This is the generic policy definition and draft catalogue, not the live central suspension issuer or admission integration. The production central series table still enforces backgammon-only and a global series-number uniqueness constraint; the case source FK points to that table. Continue by integrating external official sources with the existing central case history, preview/confirm/lift and registration eligibility (including members/reserves) without a second suspension store. Preserve the existing publication hold until this is proven. The focused synthetic test runs on the existing CI PostgreSQL job; it covers an unanticipated game, future missing series, source 1/2, legacy boundaries, and owner-only catalogue access. Fresh backup and real service TLS/rollback gates are not covered by this test.
