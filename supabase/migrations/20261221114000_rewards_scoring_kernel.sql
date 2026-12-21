BEGIN;
-- CM113: internal scoring kernel only. No trigger, public RPC, live rule seed or activation.
-- Source-specific trusted adapters and rule administration are separate release blockers.
CREATE FUNCTION rewards.cm113_score_trusted_event(p_event uuid)
RETURNS TABLE(outcome text, applied_points bigint)
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'pg_catalog'
AS $fn$
DECLARE e rewards.activity_events%ROWTYPE;
        v rewards.scoring_rule_versions%ROWTYPE;
        r rewards.scoring_rules%ROWTYPE;
        old_delta bigint;
        balance_now bigint;
        n bigint;
        identity_count bigint;
        event_operation text;
BEGIN
  IF NOT rewards.report_mode_is_active() THEN RETURN QUERY SELECT 'inactive'::text,0::bigint; RETURN; END IF;
  SELECT * INTO e FROM rewards.activity_events WHERE id=p_event FOR SHARE;
  IF NOT FOUND OR e.status<>'eligible' OR e.occurred_at IS NULL OR e.occurred_at>clock_timestamp()
    OR e.event_type NOT IN ('profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal')
    OR nullif(btrim(e.event_key),'') IS NULL OR nullif(btrim(e.source_ref),'') IS NULL
  THEN RAISE EXCEPTION 'Unsupported or unverified scoring event' USING ERRCODE='22023'; END IF;
  IF e.event_type='profile_photo' AND e.event_key<>'first-photo'
  THEN RAISE EXCEPTION 'Noncanonical photo claim'; END IF;
  -- Scoring is serialized across all wallet operations, including redemption and daily awards.
  SELECT available INTO balance_now FROM rewards.wallets WHERE player_id=e.player_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Wallet missing'; END IF;
  event_operation:='cm113-event:'||e.id;
  SELECT delta_available INTO old_delta FROM rewards.point_transactions WHERE operation_key=event_operation;
  IF FOUND THEN RETURN QUERY SELECT 'duplicate'::text,old_delta; RETURN; END IF;
  PERFORM 1 FROM rewards.players WHERE id=e.player_id AND status='active' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Member inactive'; END IF;
  SELECT count(*) INTO identity_count FROM rewards.identity_links l
    JOIN rewards.players m ON m.id=l.player_id AND m.auth_user_id=l.auth_user_id
    JOIN rewards.auth_account_projection a ON a.id=l.auth_user_id AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
    WHERE l.player_id=e.player_id AND l.valid_from<=e.occurred_at AND l.verified_at<=e.occurred_at
      AND (l.valid_until IS NULL OR l.valid_until>e.occurred_at) AND a.created_at<=e.occurred_at;
  IF identity_count<>1 THEN RAISE EXCEPTION 'Account eligibility unresolved'; END IF;
  SELECT * INTO r FROM rewards.scoring_rules WHERE rule_key=e.event_type AND enabled FOR SHARE;
  IF NOT FOUND THEN RETURN QUERY SELECT 'rule_disabled'::text,0::bigint; RETURN; END IF;
  SELECT count(*) INTO n FROM rewards.scoring_rule_versions WHERE rule_id=r.id AND effective_from<=e.occurred_at AND (effective_until IS NULL OR effective_until>e.occurred_at);
  IF n<>1 THEN RAISE EXCEPTION 'Rule version missing or ambiguous'; END IF;
  SELECT * INTO v FROM rewards.scoring_rule_versions WHERE rule_id=r.id AND effective_from<=e.occurred_at AND (effective_until IS NULL OR effective_until>e.occurred_at) FOR SHARE;
  IF v.frequency IS DISTINCT FROM (CASE WHEN e.event_type='profile_photo' THEN 'once' ELSE 'event' END)
    OR v.conditions IS DISTINCT FROM '{}'::jsonb OR v.cap IS NOT NULL OR v.daily_cap IS NOT NULL OR v.weekly_cap IS NOT NULL OR v.monthly_cap IS NOT NULL
    OR v.points<0 THEN RAISE EXCEPTION 'Unsupported rule version'; END IF;
  IF e.event_type='profile_photo' AND EXISTS(
    SELECT 1 FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions rv ON rv.id=t.rule_version_id
    WHERE t.player_id=e.player_id AND rv.rule_id=r.id
  ) THEN RETURN QUERY SELECT 'duplicate'::text,0::bigint; RETURN; END IF;
  n:=CASE WHEN e.event_type IN ('tournament_no_show','tournament_withdrawal') THEN -least(v.points,balance_now) ELSE v.points END;
  -- Even a zero floor is recorded. Replaying a penalty must never charge newly earned points.
  PERFORM rewards.post_delta(e.player_id,event_operation,n,n,0,0,e.event_type,NULL,e.id,v.id);
  RETURN QUERY SELECT 'applied'::text,n;
END $fn$;
REVOKE ALL ON FUNCTION rewards.cm113_score_trusted_event(uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Do not grant execution to any connected application role until its source adapter is verified.
COMMIT;
