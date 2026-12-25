\set ON_ERROR_STOP on
-- Reuse the previously verified CM112 fixture and real migrations, not prod rows.
\ir ../cm112/instant-activity.sql
CREATE SCHEMA private;
\ir ../../supabase/migrations/20261225110000_cm138_scanner_activity_dates.sql
UPDATE rewards.system_settings SET mode='active';
-- Synthetic clock-relative earlier activation and valid calendar days.
UPDATE rewards.independent_source_activation SET
 started_at=((clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-7)::timestamp AT TIME ZONE 'Asia/Tehran',
 instant_started_at=((clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-7)::timestamp AT TIME ZONE 'Asia/Tehran',
 instant_day=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-7;
INSERT INTO rewards.persian_calendar VALUES
 ('1405-09-09',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-3),
 ('1405-09-11',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-1);
-- Existing records and their dates must remain unchanged after schema migration.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.plato_id_scanner_uploads WHERE activity_date IS NOT NULL OR source_mode<>'plato_group') THEN RAISE EXCEPTION 'legacy upload changed'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE explicit_activity_date) THEN RAISE EXCEPTION 'legacy receipt flagged explicit'; END IF;
 IF (SELECT count(*) FROM rewards.point_transactions)<>3 THEN RAISE EXCEPTION 'legacy ledger modified'; END IF;
END $$;
-- Valid prior-day Beta plus a newly verified/transferred Alpha (not eligible then).
INSERT INTO public.plato_id_scanner_uploads(id,operator_id,activity_date,source_mode)
 VALUES ('00000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000011',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-2,'telegram_list');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000011',false);
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000071','00000000-0000-4000-8000-000000000061',1,'00000000-0000-4000-8000-000000000011','approved','["beta","BETA","alpha"]');
RESET ROLE;
SET ROLE rewards_report_worker;
SELECT rewards_scheduler.run_due_scanner_activity();
RESET ROLE;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000071' AND explicit_activity_date AND activity_date=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-2 AND received_at::date>=activity_date AND matched_count=1 AND status='processed' AND result->>'awarded'='10' AND result->>'review'='1') THEN RAISE EXCEPTION 'selected-day receipt incorrect: %',(SELECT result FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000071'); END IF;
 IF (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000002')<>20 OR (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000001')<>10 OR (SELECT available FROM rewards.wallets WHERE player_id='00000000-0000-4000-8000-000000000004')<>0 THEN RAISE EXCEPTION 'historical credit or identity wrong'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.activity_events WHERE player_id='00000000-0000-4000-8000-000000000002' AND activity_date=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-2) THEN RAISE EXCEPTION 'wrong ledger day'; END IF;
END $$;
-- A repeated screenshot, cross-source Telegram report, and subsequent revision must not double credit.
INSERT INTO public.plato_id_scanner_uploads(id,operator_id,activity_date,source_mode)
 VALUES ('00000000-0000-4000-8000-000000000062','00000000-0000-4000-8000-000000000011',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-2,'plato_group');
SET ROLE authenticated;
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000072','00000000-0000-4000-8000-000000000062',1,'00000000-0000-4000-8000-000000000011','approved','["@beta"]'),
 ('00000000-0000-4000-8000-000000000073','00000000-0000-4000-8000-000000000061',2,'00000000-0000-4000-8000-000000000011','approved','["gamma"]');
RESET ROLE;
INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id) VALUES('1405-09-10',1,ARRAY['beta'],123,456,101);
SET ROLE rewards_report_worker;
SELECT rewards_scheduler.run_due_scanner_activity();
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>4 OR (SELECT sum(available) FROM rewards.wallets)<>40 THEN RAISE EXCEPTION 'duplicate source/revision changed awards'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000073' AND status='review') THEN RAISE EXCEPTION 'revision should be manual'; END IF;
END $$;
-- Monthly cap already exhausted for Beta; earlier activity cannot undo newer awards.
UPDATE rewards.scoring_rule_versions SET monthly_cap=20;
INSERT INTO public.plato_id_scanner_uploads(id,operator_id,activity_date,source_mode)
 VALUES ('00000000-0000-4000-8000-000000000063','00000000-0000-4000-8000-000000000011',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-3,'telegram_list'),
 ('00000000-0000-4000-8000-000000000064','00000000-0000-4000-8000-000000000011',(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-8,'telegram_list');
SET ROLE authenticated;
INSERT INTO public.plato_id_scanner_review_revisions VALUES
 ('00000000-0000-4000-8000-000000000074','00000000-0000-4000-8000-000000000063',1,'00000000-0000-4000-8000-000000000011','approved','["beta"]'),
 ('00000000-0000-4000-8000-000000000075','00000000-0000-4000-8000-000000000064',1,'00000000-0000-4000-8000-000000000011','approved','["gamma"]');
RESET ROLE;
SET ROLE rewards_report_worker;
SELECT rewards_scheduler.run_due_scanner_activity();
RESET ROLE;
DO $$ BEGIN
 IF (SELECT sum(available) FROM rewards.wallets)<>40 THEN RAISE EXCEPTION 'cap or preactivation overcredit'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000074' AND status='processed' AND result->>'awarded'='0') THEN RAISE EXCEPTION 'cap not processed correctly'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.scanner_activity_receipts WHERE review_id='00000000-0000-4000-8000-000000000075' AND status='review' AND result->>'reason'='activity_date_outside_activation') THEN RAISE EXCEPTION 'preactivation history accepted'; END IF;
 IF has_function_privilege('authenticated','private.scanner_validate_activity_metadata()','EXECUTE') OR has_function_privilege('authenticated','rewards.award_daily_candidate(uuid)','EXECUTE') OR has_function_privilege('anon','rewards.instant_evidence_time(date,text)','EXECUTE') OR NOT has_function_privilege('rewards_report_worker','rewards.award_daily_candidate(uuid)','EXECUTE') THEN RAISE EXCEPTION 'internal permissions exposed'; END IF;
 BEGIN
  UPDATE public.plato_id_scanner_uploads SET activity_date=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date WHERE id='00000000-0000-4000-8000-000000000061';
  RAISE EXCEPTION 'metadata update was allowed';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Scanner activity date and source are immutable' THEN RAISE; END IF; END;
 BEGIN
  INSERT INTO public.plato_id_scanner_uploads(id,activity_date,source_mode) VALUES(gen_random_uuid(),(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date+1,'telegram_list');
  RAISE EXCEPTION 'future was allowed';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Scanner activity date cannot be in the future' THEN RAISE; END IF; END;
END $$;
SELECT 'CM138 historical date, current/legacy, mixed-source dedup, full-day identity, cap, revision, activation and ACL PASS' AS result;
