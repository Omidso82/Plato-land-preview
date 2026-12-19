# R26-C / CM74 — candidate capability and acceptance matrix
Transfer: PLATO-ADMIN-R26-CM74-20261219 | Task: PLATO-ADMIN-REDESIGN-R26-20261219
Owner approval: implementation only | IR ONLY | no production release
Base: 38b9ba4711f4ae7f5198d9cb89bba45c0c1f06c7 (CM70 IR release; Operations #499).
CM72 #508 SQL correction already applied and owner accepted in Production; not merged here, no SQL included. H38 #448 (69734b8d7ef11225e7df004ffce676e73b8407b1) and platform #1 remain independently controlled. RewardsH19.tsx untouched; final integration/rebase after stable H38 is mandatory.
Design references: approved R10–R25/R26-B v0.9 and central CM74; no rediscovery/reapproval.

## Actual existing capability mapping (code-level, not a live ACL audit)
All owner-card routes use existing AuthProfileContext resolved role and original RPC/RLS; no grants, backend changes, or newly fabricated capabilities. Tournament manager sees only existing assigned-event routes and corresponding per-event permission keys; direct owner URL denies. Scanner's owner-scoped upload protections remain untouched. Existing routes retained, including temporary fallback; no hidden visited mounts.
| Card | Existing primary implementation / data | Permission / gap |
|---|---|---|
| Tournaments | AdaptiveTournamentAdmin / existing engine; legacy TournamentManagerDashboard, TournamentManagerOperations, TournamentKnockoutManager, CompetitionVisuals; temporary event lifecycle, Black Friday and future drafts | Owner; delegated registrations/groups/schedule/results as before. Legacy lists exclude p05_managed when P05 flag is on. Legacy schedule for special series remains in combined series results module. No event mutation/engine change. |
| Player bank | TemporaryPlayerBank / temp players + history; ActiveIdsManager / active-ids-diagnostic; CentralSuspensionManager / central suspension RPC; existing distinct player_bans | Owner; preserve separate general-site vs series suspension; do not imply data synchronization. |
| Club | RewardsH19, existing restricted Rewards RPC/capabilities | Owner entry, backend capability checks retained. No H38 code, pause, budget, rules, accounts or membership changes. Launch remains separate; final H38 integration pending. |
| Predictions | PredictionCampaignSeriesList, Series2FinalistPredictionAdmin, adaptive engine's existing P07 tab | Owner; selected series mounts on demand; managed events open existing engine and retain roster/publication guard. |
| Telegram | Series3TelegramManager, Series4TelegramPreview + announcements + prediction report; TournamentAnnouncements existing P06; read-only ActiveIds report mode using same source | Owner; existing report/preview/destination/receipt logic unchanged. ActiveIds activation only in player bank; direct report send for this ActiveIds archive not found (gap). No new delivery mechanism. |
| Games | GameCatalog / site_games owner editor | Owner; managed competition game definitions remain existing engine. No catalog data change or new game feature. |
| News | NewsCenter / site_news and versions | Owner, existing publish/restore controls; audit completeness not proved. |
| Content/media | existing home announcement form, Series3SlidesPanel/Series3VideoManager, Series4MediaManager, Series2 poster | Owner; original Supabase/R2 routes unchanged; existing 18-slot editor remains retired. Unified asset library and comprehensive analytics not verified. |
| Users/access | admin_list_site_users, admin-delete-user, manager assignments and section permissions, ProfileAvatarAudit, Scanner access status | Owner; role-gated direct page; confirmation for manager and Scanner permission changes; no permission broadening. |
| Site pages | SitePages about/guide, draft/version/restore as provided | Owner; no additional editable public URLs invented. |
| Metrics/reports | SiteVisitDashboard, OwnerExports (profiles/tournaments/registrations/results CSV), current dashboard aggregate | Owner; no comprehensive cross-system report/Excel/metrics unless provided by existing module. Unknown count shown as dash. |
| Admin tools | existing group invite (one editor), PlatoIdScannerApp, OwnerBulkOperations, OwnerWorkspace, OwnerHelpCenter | Owner; managed events excluded from legacy bulk controls when adaptive on; no new bulk actions or global data search. Dashboard search is route-only. |
| Health/maintenance | OwnerSiteHealth (existing read probes), MaintenanceManager | Owner; no invented domain uptime, SEC015 result, resource metrics, or deployment/restore buttons. Full cross-service health not available here. |
| Audit | OwnerAuditLog / audit_logs (latest 150); club-specific security history stays in club | Owner, read-only existing event history. Universal complete cross-component audit, all failures/before-after, and complete export not established. |

## Acceptance
- R26-MAP-01/R26-ROLE-01/R26-LEGACY-03/R26-LAZY-02 local route/static tests 4/4 PASS.
- Local candidate TypeScript/Build PASS on initial code; final exact-head CI to confirm.
- Browser executable missing locally (Chromium wrapper points to absent binary). Scoped branch CI installs runner Chromium and runs tests/r26/browser.py with synthetic local session and intercepted network; no real backend access or mutation. Screenshots from that run will be fixture-only, not signed-in Production evidence.
- R26-NAV, CARD/BACK, MOB, DESK, DENY, USERS-DENY, LAZY, LEGACY, AUTH and NOWRITE IDs in browser test. No production role or real RLS mutation tests; no claim of actual JWT/server authority from fixture tests.
- Must obtain exact-head CI/screenshots and central review/owner visual acceptance, rebase nonconflicting H38/CM72 source integration when authorized, then exact R114/SEC015 in separate release authorization. No merge or publication during this assignment.

### R26-C runner recovery and legacy snapshot protection
- Run 50505242756: TypeScript + 4/4 routes PASS; Playwright 1.51 incompatible with Ubuntu 26.04, no browser artifact. Pinned supported existing runner image and browser selection; no persistent environment.
- Runs 50505574513 and 50505789032: mobile 390×844, all fourteen navigation/back checks, owner session, search, RTL, legacy/adaptive entry PASS. Artifact from run 2 (17317140109, two PNG files) visually reviewed. Run 3 identified pre-existing implicit `POST /rest/v1/competition_snapshots` when opening legacy visual builder. Request intercepted; no real backend write.
- Scope-limited candidate correction: legacy CompetitionVisuals now persists only after explicit user edit and successful roster/snapshot hydration; load/refresh/re-entry never initiate persistence. Dedicated synthetic no-write and intentional draw checks added. No data migration or server permission change.
