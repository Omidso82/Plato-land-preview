-- H25 safe rollback for the Production Rewards candidate.
-- Run only after production-base-candidate.sql has been applied, as postgres.
-- This is intentionally non-destructive: it pauses the feature and removes only
-- Rewards API access / integration hooks. It preserves all Rewards rows, the Auth
-- account projection, the existing Receiver table, its RLS flag, and service_role ACLs.
-- Restore the prior site release through the existing release path and keep the
-- public Rewards feature flag disabled. Do not DROP the Rewards schema or data.

BEGIN;

DO $rollback$
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Run this rollback as the postgres database role';
  END IF;

  IF to_regclass('rewards.system_settings') IS NOT NULL THEN
    UPDATE rewards.system_settings
       SET mode = 'paused', updated_at = clock_timestamp()
     WHERE id = 1;
  END IF;

  IF to_regclass('auth.users') IS NOT NULL THEN
    EXECUTE 'DROP TRIGGER IF EXISTS rewards_auth_projection_sync ON auth.users';
  END IF;

  IF to_regclass('public.plato_land_active_ids_reports') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS rewards_worker_report_read ON public.plato_land_active_ids_reports';
  END IF;

  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'rewards_report_worker')
     AND to_regclass('public.plato_land_active_ids_reports') IS NOT NULL THEN
    EXECUTE 'REVOKE SELECT ON TABLE public.plato_land_active_ids_reports FROM rewards_report_worker';
  END IF;

  IF to_regnamespace('rewards') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL PRIVILEGES ON SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role';
    EXECUTE 'REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role';
    EXECUTE 'REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role';
    EXECUTE 'REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA rewards FROM PUBLIC, anon, authenticated, service_role';
  END IF;

  IF to_regclass('cron.job') IS NOT NULL THEN
    DELETE FROM cron.job
     WHERE jobname IN ('rewards_daily_tehran','rewards_daily_tehran_final','rewards_manual_recovery');
  END IF;
END
$rollback$;

COMMIT;
