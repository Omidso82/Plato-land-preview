-- Production scheduler candidate. Do not install before SEC015 and acceptance gates pass.
-- This installs the proven H13/H18 cadence using the production-local report worker.
-- System mode must remain paused until final scoring acceptance.
-- Times: 00:15-00:35 Asia/Tehran = 20:45-21:05 UTC, one initial attempt + 3 retries / 5m.
-- Manual recovery runs each minute but returns immediately unless Rewards mode is active.

BEGIN;

DO $h25_schedule_preflight$
DECLARE existing_rewards_jobs boolean := false;
BEGIN
  IF current_user <> 'postgres' THEN RAISE EXCEPTION 'Run scheduler install as postgres'; END IF;
  IF to_regnamespace('rewards') IS NULL OR to_regrole('rewards_report_worker') IS NULL THEN
    RAISE EXCEPTION 'Base Rewards migration is required first';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM rewards.system_settings WHERE id=1 AND mode='paused') THEN
    RAISE EXCEPTION 'Rewards mode must be paused while installing schedule';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name='pg_cron') THEN
    RAISE EXCEPTION 'pg_cron is not available on this Production project';
  END IF;
  IF to_regnamespace('rewards_scheduler') IS NOT NULL THEN
    RAISE EXCEPTION 'Rewards scheduler schema already exists';
  END IF;
  IF to_regclass('cron.job') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (SELECT 1 FROM cron.job WHERE jobname IN (''rewards_daily_tehran'',''rewards_daily_tehran_final'',''rewards_manual_recovery''))'
      INTO existing_rewards_jobs;
    IF existing_rewards_jobs THEN
      RAISE EXCEPTION 'A Rewards scheduler job already exists; inspect before proceeding';
    END IF;
  END IF;
END
$h25_schedule_preflight$;

CREATE EXTENSION IF NOT EXISTS pg_cron;

CREATE SCHEMA rewards_scheduler AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA rewards_scheduler FROM PUBLIC,anon,authenticated,service_role;
GRANT USAGE ON SCHEMA rewards_scheduler TO rewards_report_worker;

CREATE FUNCTION rewards_scheduler.run_due_daily_reports_candidate(p_tick timestamptz DEFAULT clock_timestamp())
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog AS $daily$
DECLARE
  local_now timestamp;
  target_day date;
  report_row record;
  processed_count integer := 0;
BEGIN
  IF p_tick IS NULL THEN RETURN 0; END IF;
  local_now := p_tick AT TIME ZONE 'Asia/Tehran';
  IF local_now::time < time '00:15' OR local_now::time >= time '00:36' THEN RETURN 0; END IF;
  target_day := local_now::date - 1;
  IF NOT pg_catalog.pg_try_advisory_xact_lock(
      pg_catalog.hashtextextended('rewards-daily-report:' || target_day::text,0)) THEN
    RETURN 0;
  END IF;
  FOR report_row IN
    SELECT r.id
      FROM public.plato_land_active_ids_reports r
      JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
     WHERE c.gregorian_date=target_day
     ORDER BY r.received_at,r.id
  LOOP
    PERFORM rewards.retry_report_candidate(report_row.id,4,interval '5 minutes');
    processed_count:=processed_count+1;
  END LOOP;
  RETURN processed_count;
END
$daily$;

CREATE FUNCTION rewards_scheduler.run_reopened_reports_candidate()
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog AS $recovery$
DECLARE
  candidate record;
  attempted integer:=0;
BEGIN
  IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
  FOR candidate IN
    SELECT j.report_id
      FROM rewards.report_job_runs j
      JOIN public.plato_land_active_ids_reports r ON r.id=j.report_id
      JOIN rewards.persian_calendar c ON c.archive_date=r.archive_date
     WHERE j.retry_generation>0 AND j.status='failed'
       AND j.attempts-j.generation_start_attempt<4
       AND j.last_run_at<=clock_timestamp()-interval '5 minutes'
     ORDER BY j.last_run_at,j.report_id
  LOOP
    IF rewards.retry_report_candidate(candidate.report_id,4,interval '5 minutes') IN ('processed','failed') THEN
      attempted:=attempted+1;
    END IF;
  END LOOP;
  RETURN attempted;
END
$recovery$;

REVOKE ALL ON FUNCTION rewards_scheduler.run_due_daily_reports_candidate(timestamptz) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION rewards_scheduler.run_reopened_reports_candidate() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards_scheduler.run_due_daily_reports_candidate(timestamptz) TO rewards_report_worker;
GRANT EXECUTE ON FUNCTION rewards_scheduler.run_reopened_reports_candidate() TO rewards_report_worker;

SELECT cron.schedule('rewards_daily_tehran','45-59 20 * * *',
  'SET ROLE rewards_report_worker; SELECT rewards_scheduler.run_due_daily_reports_candidate();');
SELECT cron.schedule('rewards_daily_tehran_final','0-5 21 * * *',
  'SET ROLE rewards_report_worker; SELECT rewards_scheduler.run_due_daily_reports_candidate();');
SELECT cron.schedule('rewards_manual_recovery','* * * * *',
  'SET ROLE rewards_report_worker; SELECT rewards_scheduler.run_reopened_reports_candidate();');

COMMIT;
