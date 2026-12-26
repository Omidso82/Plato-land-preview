# Football group no-show — 2026-12-26

Owner approved: direct, evidenced one-sided absence; regulation 3–0; existing review for disputed/both absent; preserve every other match. IR only.

Baseline: rule group.score.no_show=manual_review, no awarded score. A direct forfeit from an ordinary score was rejected by recordGroupResult unless previously review_pending. The existing reward trigger reconciles the offender by stable match and registration keys; it must not be bypassed.

Candidate: football-only group opt-in direct_forfeit, configured awarded score [winning target,0], mandatory reason, UI shows persisted offender, rule revision 3 for active Football S1. Legacy games and knockout policies unchanged. The migration changes only the identified settings row; it does not change any match, penalty, suspension, or roster. Existing rules validation and public projection checked during migration. Release matching server code before enabling the opt-in; use approved release gates and verify UI, actual outcome, audit revision, unchanged standings, reward receipt and suspension using approved owner mechanisms. Do not edit protected match rows directly or impersonate an owner. If rollback is needed after a forfeit has been saved, do not erase results or revoke receipts; review before changing the rule.

Acceptance: after release, select the owner-confirmed absent participant in the affected fixture (3–0) with reason, save, confirm a single forfeit correction and penalization receipt, and register central suspension for next two official series via the authorized command if not already present.
