# PLATO LAND — Series 4 prediction slot resolution (CM96)

**Version:** 1.0  
**Date:** 2026-12-20  
**Scope:** Temporary Projects, Series 4 only — IR release candidate

## Confirmed cause

Prediction creation resolved knockout progression from the bracket's original group-slot tokens. Final and third-place choices therefore inherited values such as `E1` and `D2`, while the official bracket's `resolvedSlots` maps those tokens to real Plato IDs. The current-ID resolver cannot resolve a slot token.

## Change

- Resolve all Series 4 knockout round participants through the bracket's authoritative `resolvedSlots` map and recorded scores.
- Show a match only when both sides resolve to real participant IDs. This covers the round of 16, quarterfinals, semifinals, final, and third-place match.
- Build exact-score options from the same participant IDs used by the choice label.
- During scoring, use resolved participant IDs for new campaigns and translate legacy slot-token questions back to their saved tokens. Historical campaign questions, responses, and scoring options are not rewritten.
- This temporary tournament player registry stores Plato IDs only; no separate person-name field exists in its schema. The displayed participant label uses the resolved, current Plato ID.

## Data and release boundaries

No database, draw, result, registration, rewards, or existing prediction record is changed. The change is limited to prediction manager display and calculation code plus focused tests and this note. Release is restricted to IR and follows the exact R114 and SEC015 gates required for a static front-end change. ORG and XYZ remain unchanged.

## Targeted verification

The focused participant test covers resolved progression through each knockout round, final and third place; unresolved slots are excluded; exact-score generation and calculation use the same IDs; and legacy campaigns saved with slot tokens remain scorable.

Production read-only evidence recorded in Issue #15: final `R2-1` resolves to `_Rz_` vs `ghashang`; third place is derived from the two semifinal losers. No production query is performed by this code change.

## Status

Candidate implementation; merge, R114 binding, IR preparation, and release receipts are recorded after those steps complete.
