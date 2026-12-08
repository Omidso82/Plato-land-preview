-- Read-only postflight for the complete Production base + scheduler candidates.
-- Run only after both migrations are installed. Never prints Auth IDs or Receiver contents.
BEGIN READ ONLY;

SELECT json_build_object(
  'rewards_schema_present', to_regnamespace('rewards') IS NOT NULL,
  'scheduler_schema_present', to_regnamespace('rewards_scheduler') IS NOT NULL,
  'system_mode', (SELECT mode FROM rewards.system_settings WHERE id=1),
  'auth_projection_matches', (SELECT count(*) FROM rewards.auth_account_projection)=(SELECT count(*) FROM auth.users),
  'enabled_trusted_source_count', (SELECT count(*) FROM rewards.trusted_report_sources WHERE enabled),
  'receiver_rls_enabled', (SELECT relrowsecurity FROM pg_class WHERE oid='public.plato_land_active_ids_reports'::regclass),
  'receiver_service_role_insert', has_table_privilege('service_role','public.plato_land_active_ids_reports','INSERT'),
  'receiver_service_role_select', has_table_privilege('service_role','public.plato_land_active_ids_reports','SELECT'),
  'worker_receiver_read', has_table_privilege('rewards_report_worker','public.plato_land_active_ids_reports','SELECT')
    AND EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='plato_land_active_ids_reports' AND policyname='rewards_worker_report_read'),
  'mode_guard_is_worker_executable', has_function_privilege('rewards_report_worker','rewards.report_mode_is_active()','EXECUTE'),
  'cron_installed', EXISTS (SELECT 1 FROM pg_extension WHERE extname='pg_cron'),
  'rewards_job_schedules', (SELECT json_agg(json_build_object('name',jobname,'schedule',schedule) ORDER BY jobname)
      FROM cron.job WHERE jobname IN ('rewards_daily_tehran','rewards_daily_tehran_final','rewards_manual_recovery'))
) AS rewards_production_postflight;

ROLLBACK;
