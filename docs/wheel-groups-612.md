# Wheel grouped cards — v1.0 — 2026-12-31
Owner-approved issue #612, IR only. UI-only.
- Separate personal admin/member lists, five status cards. submitted/disputed remain explicit in active/review; rerolled/void both in closed card, distinct row labels. Unknown state never silently hidden.
- Server Iran date filters all/today/yesterday; newest day first then attempt, stable source order for ties. Counts reflect supplied history and active filter. Today match deduplicated and previous-day grace preserved. Member settled totals count only own wins and own awarded points, not club balance.
- Active populated sections default open, archives closed. Existing result submission, spin/reroll, deadlines and all RPCs remain unchanged. No member result or confirmation controls.
- No changes to database, ownership, operator/owner screens, points, prizes or pip wallet. Existing history is not deleted. Tests must use synthetic fixtures only. Deploy only after normal IR release gates.
