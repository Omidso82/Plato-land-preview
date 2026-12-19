# PLATO LAND Work 15 — R01 Release Addendum

**Task ID:** PLATO-S4-RESULTS-DISPLAY-20261214  
**Recorded:** 2026-12-14  
**Supersedes:** The pre-release status in the R01 candidate report's “R114 release gate and domains” and “Change record” sections only. The production audit, diagnosis, and code-change record remain as written there.

## Final release state

The corrected Series 4 public results view is live on **IR, ORG, and XYZ** from application merge commit [379d6d608f14dd0170aa3279025f6a607b707443](https://github.com/Omidso82/Plato-land-preview/commit/379d6d608f14dd0170aa3279025f6a607b707443). The release order was IR first, then ORG, then XYZ. On each domain, the public /series4/ results view was opened after release; Day 1 and Day 2 each showed 16 matches, and the exposed accessible names paired each participant with the correct stored score. The display is B:A from left to right, matching Player B on the left and Player A on the right in the RTL card.

### IR — R114

- Candidate PR [#449](https://github.com/Omidso82/Plato-land-preview/pull/449), head 81c3df60fe6c02f12633080a2b348899c586bc4d, merged by merge commit 379d6d608f14dd0170aa3279025f6a607b707443.
- The R114 exact candidate pin was added in private Operations PR [#349](https://github.com/Omidso82/PLATO-LAND-IR-Operations/pull/349); the fail-closed merged-candidate predicate recovery is PR [#352](https://github.com/Omidso82/PLATO-LAND-IR-Operations/pull/352), merge SHA 3219308acdb8340d7966db8095065b28bb93ce6f. The R16 positive and negative guard self-tests passed in [run 49233107636](https://github.com/Omidso82/PLATO-LAND-IR-Operations/actions/runs/49233107636).
- PREPARE run [49233399168](https://github.com/Omidso82/PLATO-LAND-IR-Operations/actions/runs/49233399168) passed. Bundle SHA-256: a5e2afe3cd25908e0d7530c4f597d296bc133317f6231ce54782f78b7c4d53d7. Expected pre-release index SHA-256: b6121a4401d5c01489a142aefc69240725bba7720784ab1b980386c7cf4adf0b.
- DEPLOY run [49233782900](https://github.com/Omidso82/PLATO-LAND-IR-Operations/actions/runs/49233782900) completed with PLATO_IR_DEPLOY_OK. Post-release index SHA-256: 11de8d996caa81c5b8ba7a9a1e80e57da19580ebc025dc725f53d2e57015372b. R114 backup run ID: 49233782900. HTTPS home/account and the Series 4 public route returned PASS; Series 3 public route parity passed; artifact provenance passed; R97 proxy/configuration hashes stayed unchanged; DB_TOUCHED=NO.
- Earlier DEPLOY attempts failed closed before installation: the first rejected the candidate because the central allowlist had not yet included the exact merged R16 candidate; the next could not access the PREPARE package on its runner. The central guard was corrected and tested, then a fresh PREPARE was run. Neither failed attempt changed live files.

### ORG

- Manual workflow run [1907 / 49234294078](https://github.com/Omidso82/Plato-land-preview/actions/runs/49234294078) succeeded on merge SHA 379d6d608f14dd0170aa3279025f6a607b707443.
- The public Series 4 route was then checked on [platoland.org](https://platoland.org/series4/). Day 1 and Day 2 both displayed 16 matches with the corrected score-to-player association.

### XYZ

- Cloudflare Pages deployment [274fa8b9-9be3-4ace-a09e-83661e957fe4](https://274fa8b9.plato-land-mirror.pages.dev) built and deployed successfully from main at commit 379d6d6; the deployment lists the custom alias platoland.xyz.
- The public Series 4 route was checked on [platoland.xyz](https://platoland.xyz/series4/). Day 1 and Day 2 both displayed 16 matches with the corrected score-to-player association.
- Automatic deployments remain paused, as before. This one deployment was retried manually; no setting was changed to resume automatic deploys.

## Final verification and scope

- Production SELECT audit: 32 completed match rows, 16 per day; public values checked against the saved A/B participant and score fields. No match-result write occurred.
- Standings and qualification calculations were reviewed and remain correctly bound to Player A/score A and Player B/score B. No standings, qualification, tournament-rule, or player data changed.
- CI and the controlled 390×844 mobile/iPhone-sized regression passed in [run 49231169225](https://github.com/Omidso82/Plato-land-preview/actions/runs/49231169225). The test verifies visible B:A order, LTR isolation, player placement, and accessible score-to-player labels. This is a synthetic browser viewport test; owner-device iPhone acceptance was not performed.
- No database/schema migration or rewards-club change was made. No paid service or new cost was incurred.
- The deployed app SHA and R114 candidate contents are unchanged by this addendum. This addendum is documentation-only and does not trigger a production release.

## Evidence links

- Pre-release R01 audit/candidate report: [WORK15_R01_RESULTS_DISPLAY_FIX_2026-12-14.md](https://github.com/Omidso82/Plato-land-preview/blob/main/docs/series4/WORK15_R01_RESULTS_DISPLAY_FIX_2026-12-14.md)
- Application PR: [#449](https://github.com/Omidso82/Plato-land-preview/pull/449)
- R114 DEPLOY: [run 49233782900](https://github.com/Omidso82/PLATO-LAND-IR-Operations/actions/runs/49233782900)
- ORG deployment: [run 49234294078](https://github.com/Omidso82/Plato-land-preview/actions/runs/49234294078)
- XYZ deployment: [Cloudflare Pages deployment](https://274fa8b9.plato-land-mirror.pages.dev)
