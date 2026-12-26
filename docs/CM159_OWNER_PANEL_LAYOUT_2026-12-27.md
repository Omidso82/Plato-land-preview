# CM159 — Owner panel layout / 2026-12-27
Owner approved a consistent, compact management interface across the panel.
- Current engine first. One collapsed archive opens previous competition routes, tools, forms, and records. Direct legacy routes remain available; no migration/deletion.
- Active prediction engine first; old prediction tools, historical competition media and legacy bans have their own closed disclosures. Active scanner, player bank, account/permissions, Telegram, health and all 14 owner dashboard cards remain accessible.
- Shared mobile spacing, smaller navigation and legacy cards, remove repeated headings and implementation-only status explanations. Preserve required permissions, validation, warnings, and controls. Dedicated adaptive tournament manager receives scoped responsive spacing.
- Scope: frontend only; no Supabase/R2/DB/role/records or public competition changes. IR only, release through exact R114 gate with rollback evidence.
- Acceptance: build/typecheck, isolated browser checks on 23 owner sections plus dashboard and archive toggles, previous auth tests. No real user data or external writes in fixtures. Release status recorded in PR closeout after verification.
