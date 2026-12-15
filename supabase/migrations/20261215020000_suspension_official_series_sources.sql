-- Resolve only the dedicated registration table for the registered official series.
-- A future series without a verified mapping remains selectable but cannot issue a case.
create function private.plato_land_suspension_registration_source(origin public.plato_land_league_series)
returns regclass
language sql stable
set search_path = ''
as $$
  select c.oid::regclass
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where origin.league_code = 'official_backgammon'
    and origin.series_number >= 3
    and origin.registration_source_key = 'id'
    and n.nspname = 'public'
    and c.relname = 'plato_land_series' || origin.series_number::text || '_registration_requests'
    and origin.registration_source_table = 'public.' || c.relname
    and c.relkind in ('r', 'p')
    and exists (
      select 1 from pg_catalog.pg_attribute a
      join pg_catalog.pg_index i on i.indrelid = a.attrelid and i.indisprimary
      where a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped
        and a.atttypid = 'pg_catalog.uuid'::regtype
        and i.indisvalid and i.indnkeyatts = 1 and i.indkey[0] = a.attnum
    )
    and exists (
      select 1 from pg_catalog.pg_attribute a
      where a.attrelid = c.oid and a.attname = 'plato_id' and not a.attisdropped
        and a.atttypid = 'pg_catalog.text'::regtype
    );
$$;

revoke all on function private.plato_land_suspension_registration_source(public.plato_land_league_series)
  from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.plato_land_suspension_admin(operation text, source_id uuid DEFAULT NULL::uuid, registration_id uuid DEFAULT NULL::uuid, case_id uuid DEFAULT NULL::uuid, decision_reason text DEFAULT NULL::text, confirmed boolean DEFAULT false, expected_targets uuid[] DEFAULT NULL::uuid[], operation_id uuid DEFAULT NULL::uuid, case_offset integer DEFAULT 0, series_number_filter integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  actor uuid := auth.uid();
  source_series public.plato_land_league_series%ROWTYPE;
  existing_case public.plato_land_suspension_records%ROWTYPE;
  player_id text;
  registration_table regclass;
  targets uuid[];
  target_details jsonb;
  response jsonb;
BEGIN
  IF actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_roles u WHERE u.user_id = actor AND u.role = 'owner'
  ) THEN
    RAISE EXCEPTION 'owner_required' USING ERRCODE = '42501';
  END IF;

  IF operation = 'series_status' THEN
    SELECT jsonb_build_object('id',s.id,'status',s.lifecycle_status) INTO response
    FROM public.plato_land_league_series s
    WHERE s.series_number = series_number_filter AND s.series_number >= 3;
    RETURN coalesce(response, jsonb_build_object('status','unavailable'));
  END IF;

  IF operation IN ('start_series', 'finish_series') THEN
    LOCK TABLE public.plato_land_league_series, public.plato_land_league_series_events IN SHARE ROW EXCLUSIVE MODE;
    SELECT * INTO source_series
    FROM public.plato_land_league_series s
    WHERE s.id = source_id AND s.series_number >= 3
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'series_not_found';
    END IF;

    IF operation = 'start_series' AND source_series.lifecycle_status = 'planned' THEN
      UPDATE public.plato_land_league_series
      SET lifecycle_status = 'started', registration_status = 'closed'
      WHERE id = source_id;

      INSERT INTO public.plato_land_league_series_events (series_id, event_type, actor_id)
      VALUES (source_id, 'official_start', actor);
      RETURN jsonb_build_object('status', 'started');
    END IF;

    IF operation = 'finish_series' AND source_series.lifecycle_status = 'started' THEN
      UPDATE public.plato_land_league_series
      SET lifecycle_status = 'completed', registration_status = 'closed'
      WHERE id = source_id;
      RETURN jsonb_build_object('status', 'completed');
    END IF;

    RETURN jsonb_build_object('status', source_series.lifecycle_status);
  END IF;

  IF operation = 'sources' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'number', s.series_number,
                     'name', s.series_name,
                     'roster_available', private.plato_land_suspension_registration_source(s) IS NOT NULL)
                     ORDER BY s.series_number), '[]'::jsonb)
    INTO response
    FROM public.plato_land_league_series s
    WHERE s.league_code = 'official_backgammon'
      AND s.series_number >= 3
      AND s.lifecycle_status <> 'cancelled'
      AND NOT EXISTS (
        SELECT 1 FROM public.plato_land_league_series_events e
        WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
      );
    RETURN response;
  END IF;

  IF operation = 'cases' THEN
    SELECT coalesce(jsonb_agg(to_jsonb(r)
      || jsonb_build_object(
        'current_target_ids', CASE WHEN r.record_status = 'active'
          THEN private.plato_land_suspension_targets(r.source_series_id) ELSE '{}'::uuid[] END,
        'current_target_names', ARRAY(SELECT s.series_name FROM unnest(CASE WHEN r.record_status = 'active' THEN private.plato_land_suspension_targets(r.source_series_id) ELSE '{}'::uuid[] END) WITH ORDINALITY t(id,pos) JOIN public.plato_land_league_series s ON s.id=t.id ORDER BY t.pos),
        'issued_target_names', ARRAY(SELECT s.series_name FROM public.plato_land_suspension_target_assignments a JOIN public.plato_land_league_series s ON s.id=a.target_series_id WHERE a.suspension_record_id=r.id ORDER BY a.target_position),
        'issued_target_ids', ARRAY(
          SELECT t.target_series_id FROM public.plato_land_suspension_target_assignments t
          WHERE t.suspension_record_id = r.id ORDER BY t.target_position
        ),
        'events', coalesce((
          SELECT jsonb_agg(to_jsonb(e) ORDER BY e.occurred_at, e.id)
          FROM public.plato_land_suspension_events e WHERE e.suspension_record_id = r.id
        ), '[]'::jsonb)
      ) ORDER BY r.created_at DESC, r.id DESC), '[]'::jsonb)
    INTO response
    FROM (SELECT * FROM public.plato_land_suspension_records
          ORDER BY created_at DESC, id DESC LIMIT 50 OFFSET greatest(case_offset, 0)) r;
    RETURN response;
  END IF;

  IF operation = 'lift' THEN
    IF nullif(btrim(decision_reason), '') IS NULL THEN
      RAISE EXCEPTION 'lift_reason_required';
    END IF;
    UPDATE public.plato_land_suspension_records SET record_status = 'lifted'
    WHERE id = case_id AND record_status = 'active';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'active_case_not_found';
    END IF;
    INSERT INTO public.plato_land_suspension_events
      (suspension_record_id, event_type, reason, actor_id)
    VALUES (case_id, 'lifted', btrim(decision_reason), actor);
    RETURN jsonb_build_object('id', case_id, 'status', 'lifted');
  END IF;

  IF operation IS NULL OR operation NOT IN ('players', 'preview', 'create') THEN
    RAISE EXCEPTION 'invalid_operation';
  END IF;

  IF operation = 'create' THEN
    IF confirmed IS DISTINCT FROM true OR operation_id IS NULL
      OR nullif(btrim(decision_reason), '') IS NULL THEN
      RAISE EXCEPTION 'confirmation_reason_and_request_id_required';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('plato_land_suspension:' || operation_id::text, 0));
    SELECT * INTO existing_case FROM public.plato_land_suspension_records r
    WHERE r.request_id = operation_id;
    IF FOUND THEN
      IF existing_case.created_by IS DISTINCT FROM actor
        OR existing_case.source_series_id IS DISTINCT FROM source_id
        OR existing_case.source_registration_key IS DISTINCT FROM registration_id::text
        OR existing_case.reason IS DISTINCT FROM btrim(decision_reason)
        OR expected_targets IS DISTINCT FROM ARRAY(
          SELECT t.target_series_id FROM public.plato_land_suspension_target_assignments t
          WHERE t.suspension_record_id = existing_case.id ORDER BY t.target_position
        ) THEN
        RAISE EXCEPTION 'request_id_conflict';
      END IF;
      RETURN jsonb_build_object('id', existing_case.id, 'status', existing_case.record_status);
    END IF;
    LOCK TABLE public.plato_land_league_series, public.plato_land_league_series_events IN SHARE MODE;
  END IF;

  SELECT * INTO source_series FROM public.plato_land_league_series s
  WHERE s.id = source_id AND s.league_code = 'official_backgammon'
    AND s.series_number >= 3 AND s.lifecycle_status <> 'cancelled'
    AND NOT EXISTS (
      SELECT 1 FROM public.plato_land_league_series_events e
      WHERE e.series_id = s.id AND e.event_type = 'official_cancellation'
    );
  IF NOT FOUND THEN
    RAISE EXCEPTION 'source_mapping_unavailable';
  END IF;

  registration_table := private.plato_land_suspension_registration_source(source_series);
  IF registration_table IS NULL THEN
    RAISE EXCEPTION 'source_mapping_unavailable';
  END IF;

  IF operation = 'players' THEN
    EXECUTE format($query$
      SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'plato_id', r.plato_id)
                      ORDER BY r.plato_id COLLATE pg_catalog."C", r.id), '[]'::jsonb)
      FROM %s r
      WHERE nullif(btrim(r.plato_id), '') IS NOT NULL
    $query$, registration_table) INTO response;
    RETURN response;
  END IF;

  IF source_series.lifecycle_status NOT IN ('started', 'completed', 'archived') THEN
    RETURN jsonb_build_object('status', 'official_start_unverified');
  END IF;

  EXECUTE format('SELECT r.plato_id FROM %s r WHERE r.id = $1 FOR SHARE', registration_table)
    INTO player_id USING registration_id;
  IF nullif(btrim(player_id), '') IS NULL THEN
    RAISE EXCEPTION 'registration_not_found';
  END IF;

  targets := private.plato_land_suspension_targets(source_id);
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'number', s.series_number,
                    'name', s.series_name) ORDER BY t.position), '[]'::jsonb)
  INTO target_details FROM unnest(targets) WITH ORDINALITY t(id, position)
  JOIN public.plato_land_league_series s ON s.id = t.id;

  IF cardinality(targets) < 2 THEN
    RETURN jsonb_build_object('status', 'insufficient_targets', 'targets', target_details);
  END IF;
  IF operation = 'preview' THEN
    RETURN jsonb_build_object('status', 'ready', 'plato_id', player_id, 'targets', target_details);
  END IF;
  IF expected_targets IS DISTINCT FROM targets THEN
    RETURN jsonb_build_object('status', 'targets_changed', 'targets', target_details);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('plato_land_eligibility:' || btrim(player_id), 0));

  INSERT INTO public.plato_land_suspension_records
    (plato_id, source_series_id, source_registration_table, source_registration_key,
     violation_type, reason, record_status, created_by, request_id)
  VALUES (player_id, source_id, source_series.registration_source_table, registration_id::text,
          'unauthorized_withdrawal_after_official_start', btrim(decision_reason), 'active', actor, operation_id)
  RETURNING * INTO existing_case;

  INSERT INTO public.plato_land_suspension_target_assignments
    (suspension_record_id, target_series_id, target_position)
  SELECT existing_case.id, t.id, t.position::smallint
  FROM unnest(targets) WITH ORDINALITY t(id, position);

  RETURN jsonb_build_object('id', existing_case.id, 'status', 'active', 'targets', target_details);
END;
$function$;
