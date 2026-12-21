-- CM109: retain manual Telegram forwarding and verify scanner report provenance.
ALTER TABLE public.plato_id_scanner_telegram_deliveries
  ADD COLUMN club_source_bot_id bigint,
  ADD COLUMN club_message_id bigint,
  ADD CONSTRAINT scanner_club_proof_pair CHECK (
    (club_source_bot_id IS NULL AND club_message_id IS NULL) OR
    (club_source_bot_id IS NOT NULL AND club_message_id IS NOT NULL AND club_source_bot_id > 0 AND club_message_id > 0)
  );
ALTER TABLE public.plato_land_active_ids_reports
  ADD COLUMN scanner_delivery_id uuid UNIQUE;

-- Internal source of truth: only a complete successful server-owned delivery can qualify.
CREATE FUNCTION rewards.scanner_forward_archive(p_delivery uuid)
RETURNS TABLE(report_version_id uuid, archive_date text, plato_ids text[], source_bot_id bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
  SELECT v.id, v.payload->'club_archive'->>'archive_date', a.ids, d.club_source_bot_id
    FROM public.plato_id_scanner_telegram_deliveries d
    JOIN public.plato_id_scanner_report_versions v
      ON v.id=d.report_version_id AND v.created_by=d.created_by
    JOIN rewards.persian_calendar c
      ON c.archive_date=v.payload->'club_archive'->>'archive_date'
    CROSS JOIN LATERAL (
      SELECT array_agg(x ORDER BY x COLLATE "C") AS ids,
             count(*) AS n, count(DISTINCT x) AS distinct_n,
             bool_and(x IS NOT NULL AND x<>'' AND x=lower(btrim(x))
                 AND left(x,1)<>'@' AND length(x)<=128 AND x !~ '[[:space:][:cntrl:]]') AS valid
      FROM jsonb_array_elements_text(
        CASE WHEN jsonb_typeof(v.payload->'club_archive'->'plato_ids')='array'
        THEN v.payload->'club_archive'->'plato_ids' ELSE '[]'::jsonb END
      ) x
    ) a
    WHERE d.id=p_delivery AND d.delivery_status='sent' AND d.destination_key='test_group'
      AND d.club_source_bot_id>0 AND d.club_message_id>0
      AND d.message_ids @> jsonb_build_array(d.club_message_id)
      AND d.sent_at IS NOT NULL AND v.report_kind='telegram_ids'
      AND EXISTS(SELECT 1 FROM public.user_roles u WHERE u.user_id=v.created_by AND u.role='owner')
      AND c.gregorian_date < (d.sent_at AT TIME ZONE 'Asia/Tehran')::date
      AND v.period_key=to_char(c.gregorian_date,'YYYY-MM-DD')||'..'||to_char(c.gregorian_date,'YYYY-MM-DD')
      AND a.n>0 AND a.n=a.distinct_n AND a.valid
      AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(v.payload->'club_archive'->'plato_ids')='array'
        THEN v.payload->'club_archive'->'plato_ids' ELSE '[]'::jsonb END
      ) j WHERE jsonb_typeof(j)<>'string');
$$;
REVOKE ALL ON FUNCTION rewards.scanner_forward_archive(uuid) FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION rewards.scanner_forward_provenance_matches(p_report uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
  SELECT EXISTS(
    SELECT 1 FROM public.plato_land_active_ids_reports r
    CROSS JOIN LATERAL rewards.scanner_forward_archive(r.scanner_delivery_id) a
    WHERE r.id=p_report AND a.archive_date=r.archive_date
      AND a.source_bot_id=r.source_bot_id AND a.plato_ids=r.plato_ids
      AND cardinality(a.plato_ids)=r.declared_count
      AND EXISTS(SELECT 1 FROM rewards.trusted_report_sources t WHERE t.sender_id=r.sender_telegram_id AND t.enabled)
  );
$$;
REVOKE ALL ON FUNCTION rewards.scanner_forward_provenance_matches(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION rewards.scanner_forward_provenance_matches(uuid) TO rewards_report_worker;

CREATE FUNCTION public.rewards_import_scanner_forward(
  p_report_version_id uuid,p_archive_date text,p_declared_count integer,
  p_source_bot_id bigint,p_sender_telegram_id bigint,p_telegram_update_id bigint
) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE delivery uuid; ids text[]; existing_id uuid;
BEGIN
  IF p_report_version_id IS NULL OR p_archive_date IS NULL OR p_declared_count IS NULL OR p_declared_count<1
     OR p_source_bot_id IS NULL OR p_source_bot_id<1 OR p_sender_telegram_id IS NULL
     OR p_telegram_update_id IS NULL OR p_telegram_update_id<0
     OR NOT EXISTS(SELECT 1 FROM rewards.trusted_report_sources t WHERE t.sender_id=p_sender_telegram_id AND t.enabled)
  THEN RETURN 'invalid'; END IF;
  SELECT d.id,a.plato_ids INTO delivery,ids
  FROM public.plato_id_scanner_telegram_deliveries d
  CROSS JOIN LATERAL rewards.scanner_forward_archive(d.id) a
  WHERE d.report_version_id=p_report_version_id AND a.source_bot_id=p_source_bot_id
    AND a.archive_date=p_archive_date AND cardinality(a.plato_ids)=p_declared_count
  ORDER BY d.sent_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN 'invalid'; END IF;
  LOCK TABLE public.plato_land_active_ids_reports IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
    WHERE t.archive_date=p_archive_date
    AND ARRAY(SELECT lower(btrim(z)) FROM unnest(t.plato_ids) z ORDER BY lower(btrim(z)) COLLATE "C") IS DISTINCT FROM ids)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
    WHERE t.telegram_update_id=p_telegram_update_id AND t.scanner_delivery_id IS DISTINCT FROM delivery)
  THEN RETURN 'conflict'; END IF;
  IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t WHERE t.scanner_delivery_id=delivery)
    OR EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports t
      WHERE t.archive_date=p_archive_date AND (t.scanner_delivery_id IS NOT NULL OR EXISTS(
        SELECT 1 FROM rewards.trusted_report_sources s WHERE s.bot_id=t.source_bot_id AND s.sender_id=t.sender_telegram_id AND s.enabled)))
  THEN RETURN 'duplicate'; END IF;
  INSERT INTO public.plato_land_active_ids_reports(archive_date,declared_count,plato_ids,source_bot_id,sender_telegram_id,telegram_update_id,scanner_delivery_id)
  VALUES(p_archive_date,p_declared_count,ids,p_source_bot_id,p_sender_telegram_id,p_telegram_update_id,delivery)
  ON CONFLICT DO NOTHING RETURNING id INTO existing_id;
  IF existing_id IS NULL THEN RETURN 'conflict'; END IF;
  RETURN 'accepted';
END;
$$;
REVOKE ALL ON FUNCTION public.rewards_import_scanner_forward(uuid,text,integer,bigint,bigint,bigint) FROM PUBLIC, anon, authenticated, rewards_report_worker;
GRANT EXECUTE ON FUNCTION public.rewards_import_scanner_forward(uuid,text,integer,bigint,bigint,bigint) TO service_role;

CREATE OR REPLACE FUNCTION rewards.validate_report_source(p_report uuid)
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog' AS $function$
DECLARE r public.plato_land_active_ids_reports%ROWTYPE;
BEGIN
SELECT * INTO r FROM public.plato_land_active_ids_reports WHERE id=p_report FOR SHARE;
IF NOT FOUND OR r.source_bot_id IS NULL OR r.sender_telegram_id IS NULL OR r.telegram_update_id IS NULL OR r.received_at IS NULL THEN RAISE EXCEPTION 'Missing provenance'; END IF;
IF r.scanner_delivery_id IS NOT NULL THEN
  IF NOT rewards.scanner_forward_provenance_matches(p_report) THEN RAISE EXCEPTION 'Untrusted scanner receipt'; END IF;
ELSE
  PERFORM 1 FROM rewards.trusted_report_sources WHERE bot_id=r.source_bot_id AND sender_id=r.sender_telegram_id AND enabled FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Untrusted source'; END IF;
END IF;
IF EXISTS(SELECT 1 FROM public.plato_land_active_ids_reports x WHERE x.id<>r.id AND x.source_bot_id=r.source_bot_id AND x.telegram_update_id=r.telegram_update_id) THEN RAISE EXCEPTION 'Duplicate source update'; END IF;
END; $function$;
