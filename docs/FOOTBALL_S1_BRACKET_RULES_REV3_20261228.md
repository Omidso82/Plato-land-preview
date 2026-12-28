# Football S1 — rule revision 3 bracket recovery (2026-12-28)

Owner approval: approved in conversation. Scope: Production database only; no frontend deployment, no change to other domains, no real match/registration/draw data writes.

## Root cause and repair
CM145 fixed draw and progressive rank projection were pinned to rules revision 2. Approved direct group forfeit 3–0 migration 20261226220511 advanced rules to revision 3. Pending projection returned no bracket, trigger would reject group finalization, and materializer wrote obsolete rules version. Migration 20261228153537 updates only three existing private functions to revision 3, explicitly checks direct-forfeit semantics and preserves previous event/group hash, scope, roster lock, permissions, tie-breakers, no-draw and fixed rank plan. Materialization now records rules revision 3. Existing projection and resolver reused; no new RPC grants.

## Verification
- Transactional preflight with rollback: FOOTBALL_R3_PREFLIGHT_PASS. Live public projection 16 matches; rank plan unchanged; synthetic 16 entrants, feeder resolution through every round, champion and third-place and completion checks passed; incomplete qualifiers rejected; ACL checks passed. Same assertions succeeded in applied migration.
- Before/after: group revision 37, finalized false; group hash 53d9562ee37f6b87cb12c8b87e41230d, match hash 38e4c561b00c24bc3318f9ff63cf7621, 35 completed of 48, no official draw yet. Identical after. Security advisory comparison: no new or removed findings in returned set.
- Public projection: 16 matches; secured ranks E1 and B1, six qualified. Live IR browser confirmed Mohammad Reza E1 and Zeynab B1 by name, 8/4/2/1/1 matches from R16 to final and third place, and expanded 16-player visual bracket.
- Real finalization and first official knockout score save remain to be observed after the outstanding group games are entered; no synthetic result inserted into Production tables, no real stage finalized by agent.

## Source and rollback
Exact applied migration: supabase/migrations/20261228153537_football_s1_rank_bracket_rules_revision3_20261228.sql. Original three function definitions retained in rollback file. Do not execute rollback after official draw creation without review; it would reintroduce the version mismatch. PR #567 is still draft/unmerged with dependency #554; source consolidation must preserve migration ordering and latest main. Runtime repair is already active without frontend deployment. No change to competition rules themselves.
