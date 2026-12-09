-- PLATO LAND H33-R3 production acceptance harness (rollback-only)
-- Purpose: exercise the installed Rewards RPCs and internal wallet/report
-- functions against synthetic rows in one PostgreSQL transaction.
-- This file is NOT a migration and MUST NOT be deployed as an Edge Function.
-- Replace __H33_TEST_ACTOR_UUID__ at execution time with the already-authorized
-- dedicated test account UUID. Run as postgres through the controlled SQL tool.
-- A transaction-local active mode is visible only to this transaction; every
-- fixture, temporary permission, mode update, and function audit row is rolled
-- back by the final ROLLBACK. Never remove the final ROLLBACK.

BEGIN;

DO $h33_r3$
DECLARE
  v_actor uuid := '__H33_TEST_ACTOR_UUID__'::uuid;
  v_player uuid;
  v_reward uuid;
  v_zero_stock_reward uuid;
  v_over_budget_reward uuid;
  v_budget uuid;
  v_over_budget uuid;
  v_request uuid;
  v_duplicate uuid;
  v_token uuid := gen_random_uuid();
  v_token_cancel uuid := gen_random_uuid();
  v_token_reject uuid := gen_random_uuid();
  v_token_deliver uuid := gen_random_uuid();
  v_token_stock uuid := gen_random_uuid();
  v_token_budget uuid := gen_random_uuid();
  v_fake_report uuid := gen_random_uuid();
  v_rule uuid;
  v_rule_version uuid;
  v_score_event uuid;
  v_simulated_event uuid;
  v_day date;
  v_day_start timestamptz;
  v_period_start date;
  v_period_end date;
  v_outcome text;
  v_points bigint;
  v_attempt text;
  v_reopened boolean;
  v_i integer;
  v_wallet record;
  v_before_mode text;
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'H33-R3 harness requires postgres role';
  END IF;

  SELECT mode INTO STRICT v_before_mode
    FROM rewards.system_settings WHERE id=1;
  IF v_before_mode <> 'paused' THEN
    RAISE EXCEPTION 'Refusing harness run: committed Rewards mode is not paused';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM rewards.auth_account_projection WHERE id=v_actor) THEN
    RAISE EXCEPTION 'Dedicated test account projection is missing';
  END IF;

  -- The mode change is uncommitted and transaction-local. Other sessions still
  -- read the committed paused value; the final ROLLBACK restores this row.
  UPDATE rewards.system_settings
     SET mode='active', updated_at=clock_timestamp()
   WHERE id=1 AND mode='paused';
  IF NOT FOUND THEN RAISE EXCEPTION 'Could not establish rollback-only test mode'; END IF;

  PERFORM set_config('request.jwt.claim.sub',v_actor::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  INSERT INTO rewards.players(status) VALUES('active') RETURNING id INTO v_player;
  INSERT INTO rewards.identity_links(player_id,auth_user_id,plato_id,valid_from,verified_at)
  VALUES(v_player,v_actor,'H33R3-'||replace(v_player::text,'-',''),
         '2000-01-01 00:00:00+00','2000-01-01 00:00:00+00');
  INSERT INTO rewards.wallets(player_id) VALUES(v_player);

  -- Temporary permissions are attached only to the dedicated test account and
  -- exist only inside this rollback-only transaction.
  INSERT INTO rewards.manager_permissions(auth_user_id,permission_key,granted_by,granted_at)
  VALUES
    (v_actor,'requests.review',v_actor,clock_timestamp()),
    (v_actor,'requests.deliver',v_actor,clock_timestamp()),
    (v_actor,'activity.review',v_actor,clock_timestamp());

  -- Make the dedicated test account eligible for a synthetic prior-day fixture
  -- without changing auth.users; projection and identity timestamps roll back.
  UPDATE rewards.auth_account_projection
     SET created_at='2000-01-01 00:00:00+00'
   WHERE id=v_actor;

  PERFORM rewards.post_delta(v_player,'h33r3:seed:'||v_player,1000,1000,0,0,
                             'H33-R3 synthetic opening balance',v_actor,NULL,NULL);

  SELECT (clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date - 1 INTO v_day;
  v_day_start := v_day::timestamp AT TIME ZONE 'Asia/Tehran';
  SELECT max(gregorian_date) INTO v_period_start
    FROM rewards.persian_calendar
   WHERE gregorian_date <= (clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date
     AND right(archive_date,2)='01';
  SELECT min(gregorian_date) INTO v_period_end
    FROM rewards.persian_calendar
   WHERE gregorian_date > v_period_start AND right(archive_date,2)='01';
  IF v_period_start IS NULL OR v_period_end IS NULL THEN
    RAISE EXCEPTION 'Current Persian budget period is not available';
  END IF;

  INSERT INTO rewards.reward_budgets(period_start,period_end,currency,limit_amount)
  VALUES(v_period_start,v_period_end,'TQ1',0) RETURNING id INTO v_budget;
  INSERT INTO rewards.reward_budgets(period_start,period_end,currency,limit_amount)
  VALUES(v_period_start,v_period_end,'TQ2',0) RETURNING id INTO v_over_budget;

  INSERT INTO rewards.reward_catalog(name,points_required,stock_total,per_player_limit,
                                     enabled,delivery_method,unit_cost,currency)
  VALUES('H33-R3 rollback reward',200,4,4,true,'manual',0,'TQ1')
  RETURNING id INTO v_reward;
  INSERT INTO rewards.reward_catalog(name,points_required,stock_total,per_player_limit,
                                     enabled,delivery_method,unit_cost,currency)
  VALUES('H33-R3 zero stock guard',200,0,4,true,'manual',0,'TQ1')
  RETURNING id INTO v_zero_stock_reward;
  INSERT INTO rewards.reward_catalog(name,points_required,stock_total,per_player_limit,
                                     enabled,delivery_method,unit_cost,currency)
  VALUES('H33-R3 zero budget guard',200,4,4,true,'manual',1,'TQ2')
  RETURNING id INTO v_over_budget_reward;

  -- Operational daily scoring path: synthetic ingestion → daily award, while
  -- using the installed scoring/cap/wallet functions and a test-only rule state.
  SELECT id INTO STRICT v_rule FROM rewards.scoring_rules WHERE rule_key='daily_activity' FOR UPDATE;
  UPDATE rewards.scoring_rules SET enabled=true WHERE id=v_rule;
  UPDATE rewards.scoring_rule_versions
     SET effective_from='2000-01-01 00:00:00+00',
         effective_until=v_day_start,points=0,frequency='daily',cap=NULL,
         daily_cap=0,weekly_cap=0,monthly_cap=0
   WHERE rule_id=v_rule AND version=1;
  UPDATE rewards.scoring_rule_versions
     SET effective_from=v_day_start,effective_until=NULL,points=0,
         frequency='daily',cap=NULL,conditions='{}'::jsonb,
         daily_cap=0,weekly_cap=0,monthly_cap=0
   WHERE rule_id=v_rule AND version=2;
  IF NOT FOUND THEN RAISE EXCEPTION 'Could not set test-only daily rule version'; END IF;

  v_outcome:=rewards.ingest_daily_candidate(
    'H33R3-'||replace(v_player::text,'-',''),v_day,'h33r3-test-only');
  IF v_outcome<>'eligible' THEN RAISE EXCEPTION 'Synthetic daily ingestion failed: %',v_outcome; END IF;
  SELECT id INTO STRICT v_score_event
    FROM rewards.activity_events
   WHERE player_id=v_player AND event_type='daily_activity' AND activity_date=v_day;
  IF rewards.award_daily_candidate(v_score_event)<>0 THEN
    RAISE EXCEPTION 'Daily scoring did not respect the approved zero-point/cap configuration';
  END IF;
  IF rewards.award_daily_candidate(v_score_event)<>0 THEN
    RAISE EXCEPTION 'Duplicate daily scoring was not suppressed';
  END IF;

  -- Manual scoring in test mode is explicitly simulation-only. The synthetic
  -- rule uses zero points so the harness introduces no unapproved score value.
  INSERT INTO rewards.scoring_rules(rule_key,enabled)
  VALUES('h33r3-simulation',true) RETURNING id INTO v_rule;
  INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,cap,conditions,effective_from)
  VALUES(v_rule,1,0,'event',NULL,'{}'::jsonb,now()-interval '2 minutes')
  RETURNING id INTO v_rule_version;
  INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,source_ref,status)
  VALUES(v_player,'h33r3-simulation','simulation-'||v_player,now()-interval '1 minute',
         'h33r3-test-only','eligible') RETURNING id INTO v_simulated_event;
  UPDATE rewards.system_settings SET mode='test',updated_at=clock_timestamp() WHERE id=1;
  SELECT outcome,calculated_points INTO v_outcome,v_points
    FROM rewards.score_event(v_simulated_event,v_rule);
  IF v_outcome<>'simulation' OR v_points<>0 THEN
    RAISE EXCEPTION 'Test-mode score simulation result mismatch';
  END IF;
  IF (SELECT available FROM rewards.wallets WHERE player_id=v_player)<>1000 THEN
    RAISE EXCEPTION 'Simulation or duplicate scoring changed the wallet unexpectedly';
  END IF;
  UPDATE rewards.system_settings SET mode='active',updated_at=clock_timestamp() WHERE id=1;

  -- Reserve is idempotent for the same member token, then cancellation and
  -- rejection both restore the reserved points through the operational RPC.
  v_request:=public.rewards_request_reward(v_reward,v_token);
  v_duplicate:=public.rewards_request_reward(v_reward,v_token);
  IF v_duplicate<>v_request THEN RAISE EXCEPTION 'Duplicate request token did not return same request'; END IF;
  SELECT * INTO STRICT v_wallet FROM rewards.wallets WHERE player_id=v_player;
  IF v_wallet.available<>800 OR v_wallet.reserved<>200 THEN
    RAISE EXCEPTION 'Reservation wallet delta mismatch';
  END IF;
  PERFORM public.rewards_manage_request(v_request,'cancelled','H33-R3 rollback cancel');
  IF (SELECT available FROM rewards.wallets WHERE player_id=v_player)<>1000
     OR (SELECT reserved FROM rewards.wallets WHERE player_id=v_player)<>0 THEN
    RAISE EXCEPTION 'Cancellation did not release points';
  END IF;

  v_request:=public.rewards_request_reward(v_reward,v_token_reject);
  PERFORM public.rewards_manage_request(v_request,'rejected','H33-R3 rollback reject');
  IF (SELECT available FROM rewards.wallets WHERE player_id=v_player)<>1000
     OR (SELECT reserved FROM rewards.wallets WHERE player_id=v_player)<>0 THEN
    RAISE EXCEPTION 'Rejection did not release points';
  END IF;

  -- Approval and simulated delivery use a zero-cost TQ1 catalog/budget.
  v_request:=public.rewards_request_reward(v_reward,v_token_deliver);
  PERFORM public.rewards_manage_request(v_request,'approved','H33-R3 rollback approve');
  PERFORM public.rewards_manage_request(v_request,'delivered','H33-R3 rollback delivery');
  SELECT * INTO STRICT v_wallet FROM rewards.wallets WHERE player_id=v_player;
  IF v_wallet.lifetime_earned<>1000 OR v_wallet.available<>800
     OR v_wallet.reserved<>0 OR v_wallet.spent<>200 THEN
    RAISE EXCEPTION 'Final wallet ledger invariant mismatch';
  END IF;

  -- Stock and budget controls fail closed with no additional request.
  BEGIN
    PERFORM public.rewards_request_reward(v_zero_stock_reward,v_token_stock);
    RAISE EXCEPTION 'Expected zero-stock guard to reject';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%Out of stock%' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.rewards_request_reward(v_over_budget_reward,v_token_budget);
    RAISE EXCEPTION 'Expected zero-budget guard to reject';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%Budget exceeded%' THEN RAISE; END IF;
  END;

  -- Retry spacing, exhaustion and authorized reopen are exercised using a
  -- random UUID that is guaranteed not to exist in the live Receiver table.
  v_attempt:=rewards.retry_report_candidate(v_fake_report,4,interval '5 minutes');
  IF v_attempt<>'failed' THEN RAISE EXCEPTION 'Synthetic absent-report failure result mismatch: %',v_attempt; END IF;
  IF rewards.retry_report_candidate(v_fake_report,4,interval '5 minutes')<>'retry_wait' THEN
    RAISE EXCEPTION 'Five-minute retry spacing guard did not wait';
  END IF;
  v_reopened:=rewards.reopen_failed_report_candidate(v_fake_report,v_actor,
                                                      'H33-R3 rollback manual reprocess');
  IF NOT v_reopened THEN RAISE EXCEPTION 'Authorized synthetic manual reopen failed'; END IF;
  FOR v_i IN 1..4 LOOP
    UPDATE rewards.report_job_runs
       SET last_run_at=clock_timestamp()-interval '5 minutes'
     WHERE report_id=v_fake_report AND status='failed';
    v_attempt:=rewards.retry_report_candidate(v_fake_report,4,interval '5 minutes');
    IF v_attempt<>'failed' THEN RAISE EXCEPTION 'Synthetic retry % did not execute: %',v_i,v_attempt; END IF;
  END LOOP;
  IF rewards.retry_report_candidate(v_fake_report,4,interval '5 minutes')<>'retry_exhausted' THEN
    RAISE EXCEPTION 'Retry exhaustion guard did not close the synthetic job';
  END IF;

  -- The real daily dispatcher is only checked outside its operating window,
  -- where its code returns before scanning Receiver rows.
  IF rewards_scheduler.run_due_daily_reports_candidate('2026-12-09 17:00:00+00')<>0 THEN
    RAISE EXCEPTION 'Out-of-window scheduler did not remain idle';
  END IF;

  RAISE NOTICE 'H33-R3 PASS: daily score/idempotency, test-mode simulation, reward reserve/dedup/cancel/reject/approve/deliver, wallet invariant, stock/budget guards, retry wait/exhaustion/manual reopen, scheduler out-of-window guard.';
  RAISE NOTICE 'H33-R3 LIMITS: no HTTP POST to the real Receiver; no independent-session concurrency; no scheduled in-window processing; no JWT tamper/expiry test; all fixture and temporary mode/permission changes are rolled back.';
END
$h33_r3$;

ROLLBACK;

-- Independent post-rollback readback. The result row is the visible output of
-- the harness and must show no synthetic Production rows or temporary grants.
SELECT json_build_object(
  'mode',(SELECT mode FROM rewards.system_settings WHERE id=1),
  'players',(SELECT count(*) FROM rewards.players),
  'test_identity_links',(SELECT count(*) FROM rewards.identity_links
                          WHERE auth_user_id='__H33_TEST_ACTOR_UUID__'::uuid),
  'wallets',(SELECT count(*) FROM rewards.wallets),
  'reward_requests',(SELECT count(*) FROM rewards.reward_requests),
  'point_transactions',(SELECT count(*) FROM rewards.point_transactions),
  'test_active_permissions',(SELECT count(*) FROM rewards.manager_permissions
                              WHERE auth_user_id='__H33_TEST_ACTOR_UUID__'::uuid AND revoked_at IS NULL),
  'report_jobs',(SELECT count(*) FROM rewards.report_job_runs),
  'audit_rows',(SELECT count(*) FROM rewards.audit_logs),
  'auth_projection_unchanged',(SELECT p.created_at=u.created_at
    FROM rewards.auth_account_projection p JOIN auth.users u ON u.id=p.id
    WHERE p.id='__H33_TEST_ACTOR_UUID__'::uuid)
) AS h33_r3_post_rollback_verification;
