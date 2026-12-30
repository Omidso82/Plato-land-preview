# Existing tournament draft navigation — 2026-12-30
## Evidence
Read-only production inspection: historical backgammon series 3 and 4 are archived; the technical and display history floors are 4. Series 5 is already allocated to an existing closed draft (32 capacity, saved rules, prize, registration window and start date; zero registrations at inspection). The screenshot error is emitted exclusively by the new-definition path when an earlier not-started event of the same game exists. This is the intended CM63 protection, not an allocation gap. No SQL, lifecycle or data update is required.
## Fix
- Distinguish creation of a brand-new tournament from editing the saved draft.
- Existing selected draft: show a shortcut to its editable details; close creation panel and focus the correct existing form.
- Same game not yet started: disable the new-definition action when the selected existing event is known; keep the server guard for all cases.
- Close creation panel after successful creation and show conflict advice inline rather than treating it as a failure of the existing draft.
- Preserve current edit-details and resize-capacity actions, technical rules, numbering, historical data, registration state and all authorization.
## Acceptance
Static source regression checks; normal candidate build/typecheck. Production owner acceptance: select series 5, use edit-existing shortcut, view existing saved information; no publication or registration action is taken by this change.
IR only. No DB mutation; no new cost.