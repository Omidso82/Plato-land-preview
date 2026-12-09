-- H24 read-only production compatibility preflight. Never applies migrations.
BEGIN READ ONLY;
SELECT current_database(), current_setting('server_version');
SELECT nspname FROM pg_namespace WHERE nspname LIKE 'rewards%';
SELECT column_name,data_type,is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='plato_land_active_ids_reports' ORDER BY ordinal_position;
SELECT grantee,privilege_type FROM information_schema.role_table_grants WHERE table_schema='public' AND table_name='plato_land_active_ids_reports' ORDER BY grantee,privilege_type;
SELECT conname,pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid=to_regclass('public.plato_land_active_ids_reports');
SELECT indexname,indexdef FROM pg_indexes WHERE schemaname='public' AND tablename='plato_land_active_ids_reports';
SELECT name,installed_version,default_version FROM pg_available_extensions WHERE name IN ('pg_cron','pgcrypto','uuid-ossp');
SELECT to_regclass('cron.job') AS scheduler_catalog;
SELECT count(*) AS existing_auth_accounts FROM auth.users;
ROLLBACK;
