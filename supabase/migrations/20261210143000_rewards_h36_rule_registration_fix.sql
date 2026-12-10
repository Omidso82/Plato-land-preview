-- PLATO LAND Rewards H36: safely supersede only unused zero-point future test versions.
-- All prior row values are retained as a complete snapshot in rewards.audit_logs.
CREATE OR REPLACE FUNCTION rewards.add_rule_version_candidate(
  p_actor uuid,p_key text,p_points bigint,p_daily bigint,p_weekly bigint,p_monthly bigint,
  p_start timestamptz,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE
  rid uuid;
  old rewards.scoring_rule_versions%ROWTYPE;
  same_start rewards.scoring_rule_versions%ROWTYPE;
  predecessor rewards.scoring_rule_versions%ROWTYPE;
  vid uuid;
  max_version integer;
  mode_now text;
  future_count integer;
  unsafe_future_count integer;
  predecessor_count integer;
  superseded_versions jsonb;
  claim_actor uuid;
BEGIN
  claim_actor:=coalesce(
    nullif(current_setting('request.jwt.claim.sub',true),''),
    (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')
  )::uuid;
  IF p_actor IS NULL OR claim_actor IS NULL OR claim_actor IS DISTINCT FROM p_actor THEN
    RAISE EXCEPTION 'Authenticated actor mismatch' USING ERRCODE='42501';
  END IF;
  PERFORM rewards.require_manager_permission(p_actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN
    RAISE EXCEPTION 'Pause the club before changing scoring rules' USING ERRCODE='55000';
  END IF;
  IF p_key IS DISTINCT FROM 'daily_activity'
     OR p_points IS NULL OR p_points<0
     OR p_start IS NULL OR p_start<=clock_timestamp()
     OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
     OR p_daily IS NULL OR p_weekly IS NULL OR p_monthly IS NULL
     OR p_daily<0 OR p_weekly<0 OR p_monthly<0
  THEN
    RAISE EXCEPTION 'Invalid rule configuration' USING ERRCODE='22023';
  END IF;

  INSERT INTO rewards.scoring_rules(rule_key,enabled)
  VALUES(p_key,false) ON CONFLICT(rule_key) DO NOTHING;
  SELECT id INTO STRICT rid
  FROM rewards.scoring_rules
  WHERE rule_key=p_key
  FOR UPDATE;

  IF EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE id=rid AND enabled) THEN
    RAISE EXCEPTION 'Pause the club before changing scoring rules' USING ERRCODE='55000';
  END IF;

  SELECT * INTO same_start
  FROM rewards.scoring_rule_versions
  WHERE rule_id=rid AND effective_from=p_start
  FOR UPDATE;
  IF FOUND THEN
    IF same_start.points=p_points
       AND same_start.frequency='daily'
       AND same_start.cap IS NULL
       AND same_start.daily_cap=p_daily
       AND same_start.weekly_cap=p_weekly
       AND same_start.monthly_cap=p_monthly
       AND same_start.conditions='{}'::jsonb
    THEN
      INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
      VALUES(p_actor,'rule.version.duplicate_submission_reused','scoring_rule_version',same_start.id,btrim(p_reason),
        jsonb_build_object('rule_key',p_key,'version',same_start.version,'effective_from',same_start.effective_from));
      RETURN same_start.id;
    END IF;
    RAISE EXCEPTION 'Conflicting rule version already exists for this start time' USING ERRCODE='23505';
  END IF;

  SELECT coalesce(max(version),0) INTO max_version
  FROM rewards.scoring_rule_versions
  WHERE rule_id=rid;

  SELECT count(*) INTO future_count
  FROM rewards.scoring_rule_versions
  WHERE rule_id=rid AND effective_from>p_start;

  SELECT count(*) INTO unsafe_future_count
  FROM rewards.scoring_rule_versions v
  WHERE v.rule_id=rid AND v.effective_from>p_start
    AND (
      v.points IS DISTINCT FROM 0 OR v.frequency IS DISTINCT FROM 'daily' OR v.cap IS NOT NULL
      OR v.daily_cap IS DISTINCT FROM 0 OR v.weekly_cap IS DISTINCT FROM 0 OR v.monthly_cap IS DISTINCT FROM 0
      OR v.conditions IS DISTINCT FROM '{}'::jsonb
      OR EXISTS(SELECT 1 FROM rewards.point_transactions t WHERE t.rule_version_id=v.id)
    );

  IF unsafe_future_count>0 THEN
    RAISE EXCEPTION 'A non-test future rule version blocks this start time' USING ERRCODE='55000';
  END IF;

  IF future_count>0 THEN
    SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.version),'[]'::jsonb)
    INTO superseded_versions
    FROM rewards.scoring_rule_versions v
    WHERE v.rule_id=rid AND v.effective_from>p_start;

    INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
    VALUES(p_actor,'rule.future_test_versions.superseded','scoring_rule',rid,btrim(p_reason),
      jsonb_build_object(
        'rule_key',p_key,
        'requested_effective_from',p_start,
        'superseded_test_versions',superseded_versions,
        'history_preserved_as_full_row_snapshots',true
      ));

    DELETE FROM rewards.scoring_rule_versions v
    WHERE v.rule_id=rid AND v.effective_from>p_start
      AND v.points=0 AND v.frequency='daily' AND v.cap IS NULL
      AND v.daily_cap IS NOT DISTINCT FROM 0 AND v.weekly_cap IS NOT DISTINCT FROM 0 AND v.monthly_cap IS NOT DISTINCT FROM 0
      AND v.conditions='{}'::jsonb
      AND NOT EXISTS(SELECT 1 FROM rewards.point_transactions t WHERE t.rule_version_id=v.id);
  END IF;

  SELECT count(*) INTO predecessor_count
  FROM rewards.scoring_rule_versions v
  WHERE v.rule_id=rid AND v.effective_from<p_start
    AND (v.effective_until IS NULL OR v.effective_until>p_start);

  IF predecessor_count>1 THEN
    RAISE EXCEPTION 'Existing rule versions overlap the requested start time' USING ERRCODE='55000';
  ELSIF predecessor_count=1 THEN
    SELECT * INTO STRICT predecessor
    FROM rewards.scoring_rule_versions v
    WHERE v.rule_id=rid AND v.effective_from<p_start
      AND (v.effective_until IS NULL OR v.effective_until>p_start)
    ORDER BY v.effective_from DESC,v.version DESC
    LIMIT 1 FOR UPDATE;
    IF predecessor.effective_until IS NOT NULL THEN
      RAISE EXCEPTION 'Existing rule version already has a conflicting end boundary' USING ERRCODE='55000';
    END IF;
    UPDATE rewards.scoring_rule_versions
    SET effective_until=p_start
    WHERE id=predecessor.id;
  END IF;

  INSERT INTO rewards.scoring_rule_versions(
    rule_id,version,points,frequency,cap,daily_cap,weekly_cap,monthly_cap,conditions,effective_from
  )
  VALUES(rid,max_version+1,p_points,'daily',NULL,p_daily,p_weekly,p_monthly,'{}'::jsonb,p_start)
  RETURNING id INTO vid;

  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(p_actor,'rule.version.create','scoring_rule_version',vid,btrim(p_reason),
    jsonb_build_object(
      'rule_key',p_key,
      'version',max_version+1,
      'points',p_points,
      'daily_cap',p_daily,
      'weekly_cap',p_weekly,
      'monthly_cap',p_monthly,
      'effective_from',p_start,
      'closed_predecessor',predecessor.id,
      'superseded_test_versions',coalesce(superseded_versions,'[]'::jsonb)
    ));
  RETURN vid;
END $fn$;
