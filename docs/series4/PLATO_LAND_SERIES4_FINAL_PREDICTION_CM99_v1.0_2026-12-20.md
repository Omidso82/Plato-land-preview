# PLATO LAND Series 4 Final Prediction — CM99
Date: 2026-12-20
Status: implementation candidate; production release pending R114

## Approved behavior
The active final prediction for `_Rz_` vs `ghashang` uses two independent integer inputs. Each is 0–7. A valid final score has no tie, the winner has 5, 6, or 7, and the loser has 0–4. This policy is scoped to the active Series 4 final campaign.

## Code changes
- Public form renders both finalist score inputs and validates a complete legal pair before submission.
- Shared exact score logic supports an optional maximum while retaining the existing 5-x canonical response format.
- The submission Edge Function checks the exact campaign, event, match, player identities, score bounds, and allowlisted response.
- Existing predictions remain readable and evaluate through the same canonical strings.

## Guarded live campaign migration
Migration `20261220023000_cm99_series4_final_score_options.sql` locks only campaign `1afedb6b-a6d6-4b7e-9dcf-3398faf95ec4`. It fails closed unless the campaign is still published/open with the approved question and exact ten old options. It appends the twenty 6-x and 7-x outcomes, records the pre-change campaign snapshot and response count in `plato_land_prediction_audit_events`, and updates no entries, results, dates, status, or prize settings.

## Verification required
- Run the focused exact score test and standard source build/typecheck on the merged candidate.
- Run the applicable exact R114 and SEC015 gates; back up and prepare rollback under existing release procedures.
- Apply the guarded migration and deploy only IR after all gates pass.
- Check active campaign and existing response counts/values read-only after release.
- Do not modify the existing participant's response. Any re-entry or correction requires a separate fairness decision.
