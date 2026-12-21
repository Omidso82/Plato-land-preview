CREATE OR REPLACE FUNCTION rewards.validate_report_source(p_report uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE;
BEGIN
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR r.source_bot_id IS NULL OR r.sender_telegram_id IS NULL OR r.telegram_update_id IS NULL OR r.received_at IS NULL THEN RAISE EXCEPTION 'Missing provenance'; END IF;
PERFORM 1 FROM rewards.trusted_report_sources WHERE bot_id=r.source_bot_id AND sender_id=r.sender_telegram_id AND enabled FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Untrusted source'; END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports x WHERE x.id<>r.id AND x.source_bot_id=r.source_bot_id AND x.telegram_update_id=r.telegram_update_id) THEN RAISE EXCEPTION 'Duplicate source update'; END IF;
END; $function$
