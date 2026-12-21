\set ON_ERROR_STOP on
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE ROLE rewards_report_worker;
CREATE SCHEMA rewards;
CREATE TABLE public.user_roles(user_id uuid, role text);
CREATE TABLE rewards.persian_calendar(archive_date text PRIMARY KEY, gregorian_date date);
CREATE TABLE rewards.trusted_report_sources(bot_id bigint,sender_id bigint,enabled boolean);
CREATE TABLE public.plato_id_scanner_report_versions(id uuid PRIMARY KEY,report_kind text,period_key text,payload jsonb,created_by uuid);
CREATE TABLE public.plato_id_scanner_telegram_deliveries(id uuid PRIMARY KEY,report_version_id uuid,destination_key text,delivery_status text,message_ids jsonb,created_by uuid,sent_at timestamptz);
CREATE TABLE public.plato_land_active_ids_reports(id uuid DEFAULT gen_random_uuid() PRIMARY KEY,archive_date text NOT NULL,declared_count integer NOT NULL,plato_ids text[] NOT NULL,source_bot_id bigint NOT NULL,sender_telegram_id bigint NOT NULL,telegram_update_id bigint UNIQUE NOT NULL,received_at timestamptz DEFAULT now() NOT NULL,UNIQUE(archive_date,plato_ids));
CREATE FUNCTION rewards.validate_report_source(p_report uuid) RETURNS void LANGUAGE plpgsql AS $$ BEGIN NULL; END $$;
REVOKE ALL ON FUNCTION rewards.validate_report_source(uuid) FROM PUBLIC;
GRANT USAGE ON SCHEMA rewards TO rewards_report_worker;
GRANT EXECUTE ON FUNCTION rewards.validate_report_source(uuid) TO rewards_report_worker;
GRANT SELECT,UPDATE ON public.plato_land_active_ids_reports,rewards.trusted_report_sources TO rewards_report_worker;
\ir ../../supabase/migrations/20261221033000_scanner_manual_forward.sql
INSERT INTO rewards.persian_calendar VALUES('1405-09-30','2026-12-21'),('1405-10-01','2026-12-22');
INSERT INTO rewards.trusted_report_sources VALUES(101,201,true);
INSERT INTO public.user_roles VALUES('00000000-0000-4000-8000-000000000001','owner');
INSERT INTO public.plato_id_scanner_report_versions VALUES
('00000000-0000-4000-8000-000000000011','telegram_ids','2026-12-21..2026-12-21','{"club_archive":{"archive_date":"1405-09-30","plato_ids":["omd82","player2"]}}','00000000-0000-4000-8000-000000000001'),
('00000000-0000-4000-8000-000000000012','telegram_ids','2026-12-21..2026-12-21','{"club_archive":{"archive_date":"1405-09-30","plato_ids":["other"]}}','00000000-0000-4000-8000-000000000001');
INSERT INTO public.plato_id_scanner_telegram_deliveries VALUES
('00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000011','test_group','sent','[1,2]','00000000-0000-4000-8000-000000000001','2026-12-22T01:00Z',102,2),
('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000012','test_group','failed','[3]','00000000-0000-4000-8000-000000000001','2026-12-22T01:00Z',102,3);
DO $$ BEGIN
IF has_function_privilege('authenticated','public.rewards_import_scanner_forward(uuid,text,integer,bigint,bigint,bigint)','execute') OR has_function_privilege('anon','public.rewards_import_scanner_forward(uuid,text,integer,bigint,bigint,bigint)','execute') OR has_function_privilege('rewards_report_worker','public.rewards_import_scanner_forward(uuid,text,integer,bigint,bigint,bigint)','execute') THEN RAISE EXCEPTION 'ACL regression'; END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports) THEN RAISE EXCEPTION 'automatic import'; END IF;
END $$;
SET ROLE service_role;
DO $$ DECLARE a uuid:='00000000-0000-4000-8000-000000000011'; b uuid:='00000000-0000-4000-8000-000000000012'; BEGIN
IF public.rewards_import_scanner_forward(a,'1405-09-30',2,101,201,1)<>'invalid' THEN RAISE EXCEPTION 'wrong source'; END IF;
IF public.rewards_import_scanner_forward(a,'1405-09-30',2,102,202,1)<>'invalid' THEN RAISE EXCEPTION 'wrong sender'; END IF;
IF public.rewards_import_scanner_forward(a,'1405-10-01',2,102,201,1)<>'invalid' THEN RAISE EXCEPTION 'wrong date'; END IF;
IF public.rewards_import_scanner_forward(a,'1405-09-30',1,102,201,1)<>'invalid' THEN RAISE EXCEPTION 'wrong count'; END IF;
IF public.rewards_import_scanner_forward(b,'1405-09-30',1,102,201,1)<>'invalid' THEN RAISE EXCEPTION 'failed delivery'; END IF;
IF public.rewards_import_scanner_forward(a,'1405-09-30',2,102,201,1)<>'accepted' THEN RAISE EXCEPTION 'valid owner forward'; END IF;
IF public.rewards_import_scanner_forward(a,'1405-09-30',2,102,201,2)<>'duplicate' THEN RAISE EXCEPTION 'duplicate import'; END IF;
END $$;
RESET ROLE;
UPDATE public.plato_id_scanner_telegram_deliveries SET delivery_status='sent' WHERE id='00000000-0000-4000-8000-000000000022';
SET ROLE service_role;
DO $$ BEGIN
IF public.rewards_import_scanner_forward('00000000-0000-4000-8000-000000000012','1405-09-30',1,102,201,3)<>'conflict' THEN RAISE EXCEPTION 'conflicting report'; END IF;
END $$;
RESET ROLE;
INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id) VALUES('1405-10-01',1,ARRAY['legacy'],101,201,4);
SET ROLE rewards_report_worker;
DO $$ DECLARE r record; BEGIN
FOR r IN SELECT id FROM public.plato_land_active_ids_reports LOOP PERFORM rewards.validate_report_source(r.id); END LOOP;
END $$;
RESET ROLE;
DO $$ BEGIN
IF (SELECT count(*) FROM public.plato_land_active_ids_reports)<>2 OR NOT EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports WHERE plato_ids=ARRAY['omd82','player2'] AND scanner_delivery_id IS NOT NULL) THEN RAISE EXCEPTION 'unexpected reports'; END IF;
END $$;
SELECT 'CM109 isolated SQL regression passed' AS result;
