# CM151 — Independent champion prediction window (2026-12-26)
Owner approval: champion prediction start/end independent of tournament kickoff; maximum until the final begins. Regular winner/exact predictions keep each fixture deadline. Applies across tournaments. No actual prediction is published or deadline configured by this change.
Observed: football kickoff 2026-12-26 17:30 UTC (5 Dey 21:00 Tehran), no final draw yet, zero existing predictions at read-only inspection. The previous window logic rejected the owner's 7 Dey deadline.
- Scope planner, manual creator, saved draft editor and publish gate use real final time from stored/public draw (earlier valid limit wins), not event start.
- No final scheduled: before kickoff keep a safe default; after kickoff require explicit deadline; missing date excludes champion from bulk save/publish until configured. Champion options retain existing participant identity and Plato IDs.
- Live database answer gate hard-stops at scheduled final start or recorded final decision even if a published deadline subsequently exceeds the final time. No changes to answer history, published windows, tournament results, roster, prizes, club, or grants.
- If the final is unscheduled, a live start cannot be inferred; owner must schedule final accurately before it starts. Final result also blocks entries. Public UI follows published schedule; live database is authoritative for submissions.
- IR only; exact approved gate and release verification required. No cost or new environment.
