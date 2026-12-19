# PLATO LAND — Series 4 predictions CM96 + CM97

**Version:** 1.1  
**Date:** 2026-12-20  
**Scope:** Temporary Projects, Series 4 only — integrated IR candidate

## CM96 — participant resolution

Prediction creation and scoring resolve knockout participants through the official bracket's `resolvedSlots` and recorded progression. The resolved participant IDs are used consistently for labels and exact-score choices. Unresolved pairs are omitted. Legacy campaigns continue to score against their saved slot-token options. The existing draw, results, questions, responses, and prediction records are not rewritten.

The temporary tournament registry holds Plato IDs only; it has no separate person-name field.

## CM97 — final prediction result publication

When the owner closes a Series 4 campaign, its response gate sets `is_open=false` while the campaign can retain `status='published'`. The final-result database contract requires a published result to accompany a `closed` or `archived` campaign status. The owner publication path now transitions only an eligible, already closed-response campaign from `published` to `closed` in the same update as the explicit result publication.

The write is conditional on the campaign ID, event key, previously loaded `updated_at`, `is_open=false`, and current status in `published|closed`; it verifies one returned row and refreshes the UI from that saved row. Draft, archived, open, reopened, or stale campaign state fails closed. Existing public result update behavior remains available for a closed campaign.

This code change does not publish any real campaign result. The owner will publish from the panel after the release.

## R114 CM96 ancestry/provenance correction

The R114 gate already allowed CM96's exact merged PR identity, but candidate dispatch lacked a CM96 merged-provenance branch. It consequently fell through to the generic unmerged-head equality check and rejected the valid merge SHA. The release gate correction will pin exact merge ancestry, PR head, first parent, and approved cumulative file set; the generic fail-closed check remains in place for all other candidates.

## Data and release boundaries

No database schema or policy, tournament draw, tournament result, registration, answer, vote, reward, or prior prediction record is modified by this implementation. CM97 changes only the campaign status and public result configuration after an explicit owner action in the panel. Release scope is IR only; ORG and XYZ remain unchanged. No new environment or paid service is used.

## Targeted verification

CM96's five previously passing participant tests are retained and are not repeated. The new CM97 focused tests cover published/closed eligibility, rejection of open/reopened campaigns, rejection of draft/archived campaigns, and fail-closed unknown states. The guarded database write requires an unchanged `updated_at`, closed response gate, and eligible campaign status, then requires exactly one returned row.

Production campaign values cited in Issue #15 were read-only evidence. No live campaign result is changed here.
