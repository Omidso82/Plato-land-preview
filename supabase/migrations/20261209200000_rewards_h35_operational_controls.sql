-- H35 controlled Rewards admin operations. All configuration-changing paths require paused mode.
CREATE OR REPLACE FUNCTION rewards.add_rule_version_candidate(
  p_actor uuid,p_key text,p_points bigint,p_daily bigint,p_weekly bigint,p_monthly bigint,
  p_start timestamptz,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE rid uuid; old rewards.scoring_rule_versions%ROWTYPE; vid uuid; mode_now text;
BEGIN
  PERFORM rewards.require_manager_permission(p_actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing scoring rules' USING ERRCODE='55000'; END IF;
  IF p_key IS DISTINCT FROM 'daily_activity' OR p_points IS NULL OR p_points<0 OR p_start IS NULL
     OR p_start<=clock_timestamp() OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
     OR p_daily IS NULL OR p_weekly IS NULL OR p_monthly IS NULL OR p_daily<0 OR p_weekly<0 OR p_monthly<0
  THEN RAISE EXCEPTION 'Invalid rule configuration' USING ERRCODE='22023'; END IF;
  INSERT INTO rewards.scoring_rules(rule_key,enabled) VALUES(p_key,false) ON CONFLICT(rule_key) DO NOTHING;
  SELECT id INTO STRICT rid FROM rewards.scoring_rules WHERE rule_key=p_key FOR UPDATE;
  SELECT * INTO old FROM rewards.scoring_rule_versions WHERE rule_id=rid ORDER BY version DESC LIMIT 1;
  IF FOUND THEN
    IF old.effective_until IS NOT NULL OR p_start<=old.effective_from THEN RAISE EXCEPTION 'Invalid version boundary' USING ERRCODE='22023'; END IF;
    UPDATE rewards.scoring_rule_versions SET effective_until=p_start WHERE id=old.id;
  END IF;
  INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,daily_cap,weekly_cap,monthly_cap,effective_from)
  VALUES(rid,coalesce(old.version,0)+1,p_points,'daily',p_daily,p_weekly,p_monthly,p_start) RETURNING id INTO vid;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(p_actor,'rule.version.create','scoring_rule_version',vid,btrim(p_reason),
    jsonb_build_object('previous',old.id,'points',p_points,'daily_cap',p_daily,'weekly_cap',p_weekly,'monthly_cap',p_monthly,'effective_from',p_start));
  RETURN vid;
END $fn$;

CREATE OR REPLACE FUNCTION rewards.set_budget_candidate(
 p_actor uuid,p_start date,p_end date,p_currency text,p_limit numeric,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE bid uuid; old_limit numeric; used numeric; a text; z text; mode_now text;
BEGIN
  PERFORM rewards.require_manager_permission(p_actor,'budget.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing budgets' USING ERRCODE='55000'; END IF;
  IF p_start IS NULL OR p_end IS NULL OR p_end-p_start NOT BETWEEN 29 AND 31 OR p_currency IS NULL
     OR p_currency !~ '^[A-Z]{3}$' OR p_currency='XXX' OR p_limit IS NULL
     OR p_limit::text IN ('NaN','Infinity','-Infinity') OR p_limit<0
     OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
  THEN RAISE EXCEPTION 'Invalid budget' USING ERRCODE='22023'; END IF;
  SELECT archive_date INTO a FROM rewards.persian_calendar WHERE gregorian_date=p_start;
  SELECT archive_date INTO z FROM rewards.persian_calendar WHERE gregorian_date=p_end;
  IF a IS NULL OR z IS NULL OR right(a,2)<>'01' OR right(z,2)<>'01'
     OR EXISTS(SELECT 1 FROM rewards.persian_calendar WHERE gregorian_date>p_start AND gregorian_date<p_end AND right(archive_date,2)='01')
  THEN RAISE EXCEPTION 'Invalid Persian month' USING ERRCODE='22023'; END IF;
  INSERT INTO rewards.reward_budgets(period_start,period_end,currency,limit_amount)
  VALUES(p_start,p_end,p_currency,0) ON CONFLICT(period_start,period_end,currency) DO NOTHING;
  SELECT id,limit_amount INTO STRICT bid,old_limit FROM rewards.reward_budgets
   WHERE period_start=p_start AND period_end=p_end AND currency=p_currency FOR UPDATE;
  SELECT coalesce(sum(cost_snapshot),0) INTO used FROM rewards.reward_requests
   WHERE budget_id=bid AND status IN ('pending','approved','delivered');
  IF p_limit<used THEN RAISE EXCEPTION 'Budget below commitments' USING ERRCODE='22023'; END IF;
  UPDATE rewards.reward_budgets SET limit_amount=p_limit WHERE id=bid;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(p_actor,'budget.set','reward_budget',bid,btrim(p_reason),jsonb_build_object('before',old_limit,'after',p_limit,'committed',used));
  RETURN bid;
END $fn$;

CREATE OR REPLACE FUNCTION rewards.set_catalog_candidate(
 p_actor uuid,p_id uuid,p_name text,p_points bigint,p_stock integer,p_limit integer,
 p_cost numeric,p_currency text,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $fn$
DECLARE old rewards.reward_catalog%ROWTYPE; rid uuid; used bigint; mode_now text;
BEGIN
  PERFORM rewards.require_manager_permission(p_actor,'catalog.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing rewards' USING ERRCODE='55000'; END IF;
  IF nullif(btrim(p_name),'') IS NULL OR length(p_name)>120 OR p_points IS NULL OR p_points<=0
     OR p_stock IS NULL OR p_stock<0 OR p_limit IS NULL OR p_limit<=0
     OR p_cost IS NULL OR p_cost<0 OR p_cost::text IN ('NaN','Infinity','-Infinity')
     OR p_currency IS NULL OR p_currency !~ '^[A-Z]{3}$' OR p_currency='XXX'
     OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
  THEN RAISE EXCEPTION 'Invalid catalog' USING ERRCODE='22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO rewards.reward_catalog(name,points_required,stock_total,per_player_limit,delivery_method,unit_cost,currency,enabled)
    VALUES(btrim(p_name),p_points,p_stock,p_limit,'manual',p_cost,p_currency,false) RETURNING id INTO rid;
  ELSE
    SELECT * INTO STRICT old FROM rewards.reward_catalog WHERE id=p_id FOR UPDATE;
    SELECT count(*) INTO used FROM rewards.reward_requests WHERE reward_id=p_id AND status IN ('pending','approved','delivered');
    IF p_stock<used OR (used>0 AND old.currency IS DISTINCT FROM p_currency) THEN RAISE EXCEPTION 'Existing commitments' USING ERRCODE='22023'; END IF;
    UPDATE rewards.reward_catalog SET name=btrim(p_name),points_required=p_points,stock_total=p_stock,
      per_player_limit=p_limit,unit_cost=p_cost,currency=p_currency WHERE id=p_id RETURNING id INTO rid;
  END IF;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  SELECT p_actor,'catalog.set','reward_catalog',rid,btrim(p_reason),jsonb_build_object('before',to_jsonb(old),'after',to_jsonb(c))
  FROM rewards.reward_catalog c WHERE c.id=rid;
  RETURN rid;
END $fn$;

CREATE OR REPLACE FUNCTION public.rewards_set_membership_tier(
 p_tier_id uuid,p_name text,p_threshold bigint,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); tier_id uuid; old_row rewards.membership_tiers%ROWTYPE; mode_now text;
BEGIN
  IF actor IS NULL OR NOT rewards.session_account_exists(actor) THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  PERFORM rewards.require_manager_permission(actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before editing membership tiers' USING ERRCODE='55000'; END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 80 OR p_threshold IS NULL OR p_threshold<0
     OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
  THEN RAISE EXCEPTION 'Invalid tier configuration' USING ERRCODE='22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('rewards.membership_tiers',0));
  IF EXISTS(SELECT 1 FROM rewards.membership_tiers t WHERE lower(t.name)=lower(btrim(p_name)) AND (p_tier_id IS NULL OR t.id<>p_tier_id))
  THEN RAISE EXCEPTION 'Tier name already exists' USING ERRCODE='23505'; END IF;
  IF p_tier_id IS NULL THEN
    tier_id:=gen_random_uuid();
    INSERT INTO rewards.membership_tiers(id,name,threshold,enabled) VALUES(tier_id,btrim(p_name),p_threshold,false);
  ELSE
    SELECT * INTO old_row FROM rewards.membership_tiers WHERE id=p_tier_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Tier not found' USING ERRCODE='P0002'; END IF;
    tier_id:=p_tier_id;
    UPDATE rewards.membership_tiers SET name=btrim(p_name),threshold=p_threshold,enabled=false WHERE id=tier_id;
  END IF;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(actor,'tier.configure','membership_tier',tier_id,btrim(p_reason),
    jsonb_build_object('before',to_jsonb(old_row),'after',jsonb_build_object('name',btrim(p_name),'threshold',p_threshold,'enabled',false)));
  RETURN tier_id;
END $fn$;

CREATE OR REPLACE FUNCTION rewards.launch_blockers() RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE blockers text[]:=ARRAY[]::text[]; local_day date; day_start timestamptz; next_day_start timestamptz;
  month_start date; month_end date;
BEGIN
  local_day:=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date;
  day_start:=local_day::timestamp AT TIME ZONE 'Asia/Tehran';
  next_day_start:=(local_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
  IF NOT EXISTS(
    SELECT 1 FROM rewards.scoring_rules r JOIN rewards.scoring_rule_versions v ON v.rule_id=r.id
    WHERE r.rule_key='daily_activity' AND r.enabled AND v.frequency='daily' AND v.conditions='{}'::jsonb
      AND v.points>0 AND v.daily_cap>0 AND v.weekly_cap>0 AND v.monthly_cap>0
      AND v.effective_from<=day_start AND (v.effective_until IS NULL OR v.effective_until>=next_day_start)
  ) THEN blockers:=array_append(blockers,'daily_activity_rule_missing'); END IF;
  IF NOT EXISTS(SELECT 1 FROM rewards.membership_tiers WHERE enabled)
     OR EXISTS(SELECT 1 FROM rewards.membership_tiers WHERE enabled GROUP BY threshold HAVING count(*)>1)
  THEN blockers:=array_append(blockers,'membership_tiers_missing'); END IF;
  IF NOT EXISTS(
    SELECT 1 FROM rewards.reward_catalog c
    WHERE c.enabled AND (c.starts_at IS NULL OR c.starts_at<=clock_timestamp())
      AND (c.ends_at IS NULL OR c.ends_at>clock_timestamp())
  ) THEN blockers:=array_append(blockers,'active_reward_missing'); END IF;
  IF EXISTS(
    SELECT 1 FROM rewards.reward_catalog c
    WHERE c.enabled AND (c.starts_at IS NULL OR c.starts_at<=clock_timestamp())
      AND (c.ends_at IS NULL OR c.ends_at>clock_timestamp())
      AND (c.points_required<=0 OR c.stock_total<=0 OR c.per_player_limit IS NULL OR c.per_player_limit<=0
        OR c.unit_cost IS NULL OR c.unit_cost<0 OR c.currency IS NULL OR c.currency !~ '^[A-Z]{3}$' OR c.currency='XXX'
        OR c.delivery_method IS DISTINCT FROM 'manual'
        OR c.stock_total <= (SELECT count(*) FROM rewards.reward_requests q WHERE q.reward_id=c.id AND q.status IN ('pending','approved','delivered')))
  ) THEN blockers:=array_append(blockers,'reward_stock_invalid'); END IF;
  SELECT m.gregorian_date,
         (SELECT min(n.gregorian_date) FROM rewards.persian_calendar n
           WHERE n.gregorian_date>m.gregorian_date AND right(n.archive_date,2)='01')
    INTO month_start,month_end
  FROM rewards.persian_calendar c
  JOIN rewards.persian_calendar m ON left(m.archive_date,7)=left(c.archive_date,7) AND right(m.archive_date,2)='01'
  WHERE c.gregorian_date=local_day;
  IF month_start IS NULL OR month_end IS NULL OR EXISTS(
    SELECT 1 FROM rewards.reward_catalog c
    WHERE c.enabled AND (c.starts_at IS NULL OR c.starts_at<=clock_timestamp())
      AND (c.ends_at IS NULL OR c.ends_at>clock_timestamp())
      AND (c.unit_cost IS NULL OR c.currency IS NULL OR NOT EXISTS(
        SELECT 1 FROM rewards.reward_budgets b
        WHERE b.period_start=month_start AND b.period_end=month_end AND b.currency=c.currency
          AND b.limit_amount - (SELECT coalesce(sum(q.cost_snapshot),0) FROM rewards.reward_requests q
            WHERE q.budget_id=b.id AND q.status IN ('pending','approved','delivered')) >= c.unit_cost
      ))
  ) THEN blockers:=array_append(blockers,'reward_budget_missing'); END IF;
  RETURN blockers;
END $fn$;
REVOKE ALL ON FUNCTION rewards.launch_blockers() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION rewards.launch_blockers() TO rewards_settings_writer;

CREATE OR REPLACE FUNCTION public.rewards_manager_launch_readiness()
RETURNS TABLE(check_key text,ready boolean,detail text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; blockers text[];
BEGIN
  PERFORM rewards.require_manager_permission(actor,'settings.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1;
  blockers:=rewards.launch_blockers();
  RETURN QUERY
  SELECT x.check_key, NOT (x.check_key=ANY(blockers)), x.detail
  FROM (VALUES
    ('daily_activity_rule_missing'::text,'قانون روزانهٔ معتبر باید برای تمام روز تهران پوشش داشته باشد و امتیاز و سه سقف آن مثبت و مصوب باشند.'::text),
    ('membership_tiers_missing'::text,'حداقل یک سطح عضویت فعال و بدون آستانهٔ تکراری لازم است.'::text),
    ('active_reward_missing'::text,'حداقل یک جایزهٔ فعال و در بازهٔ نمایش لازم است.'::text),
    ('reward_stock_invalid'::text,'هر جایزهٔ فعال باید امتیاز، موجودی، محدودیت عضو، هزینه و روش تحویل معتبر داشته باشد.'::text),
    ('reward_budget_missing'::text,'بودجهٔ ماه فارسی جاری باید برای واحد پول هر جایزهٔ فعال، تعهدها را پوشش دهد.'::text)
  ) AS x(check_key,detail);
  RETURN QUERY SELECT 'club_mode'::text, mode_now='paused', CASE WHEN mode_now='paused' THEN 'باشگاه در حالت توقف امن است.' ELSE 'پیش از فعال‌سازی، وضعیت باشگاه باید paused باشد.' END;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_manager_launch_readiness() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_manager_launch_readiness() TO authenticated;

CREATE OR REPLACE FUNCTION public.rewards_set_mode(p_mode text,p_reason text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); old_mode text; blockers text[];
BEGIN
  PERFORM rewards.require_manager_permission(actor,'settings.manage');
  IF p_mode IS NULL OR p_mode NOT IN ('paused','test','active') OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500
  THEN RAISE EXCEPTION 'Invalid mode or reason' USING ERRCODE='22023'; END IF;
  SELECT mode INTO STRICT old_mode FROM rewards.system_settings WHERE id=1 FOR UPDATE;
  IF old_mode=p_mode THEN RETURN p_mode; END IF;
  IF p_mode='active' THEN
    IF old_mode IS DISTINCT FROM 'paused' THEN blockers:=ARRAY['mode_not_paused']; ELSE blockers:=rewards.launch_blockers(); END IF;
    IF cardinality(blockers)>0 THEN
      INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details)
      VALUES(actor,'activation.blocked','system_settings',btrim(p_reason),jsonb_build_object('mode',old_mode,'blockers',blockers));
      RETURN 'blocked:'||blockers[1];
    END IF;
  END IF;
  UPDATE rewards.system_settings SET mode=p_mode,updated_at=clock_timestamp() WHERE id=1;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details)
  VALUES(actor,'set_mode','system_settings',btrim(p_reason),jsonb_build_object('before',old_mode,'after',p_mode));
  RETURN p_mode;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_set_mode(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_set_mode(text,text) TO authenticated,rewards_settings_writer,postgres,supabase_admin;

CREATE OR REPLACE FUNCTION public.rewards_set_scoring_rule_enabled(
 p_rule_id uuid,p_enabled boolean,p_reason text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; current_enabled boolean;
BEGIN
  PERFORM rewards.require_manager_permission(actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing scoring rules' USING ERRCODE='55000'; END IF;
  IF p_rule_id IS NULL OR p_enabled IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500 THEN RAISE EXCEPTION 'Invalid rule toggle' USING ERRCODE='22023'; END IF;
  SELECT enabled INTO STRICT current_enabled FROM rewards.scoring_rules WHERE id=p_rule_id FOR UPDATE;
  IF p_enabled AND NOT EXISTS(SELECT 1 FROM rewards.scoring_rule_versions v WHERE v.rule_id=p_rule_id AND v.frequency='daily'
    AND v.points>0 AND v.daily_cap>0 AND v.weekly_cap>0 AND v.monthly_cap>0 AND v.conditions='{}'::jsonb)
  THEN RAISE EXCEPTION 'Rule has no valid scoring version' USING ERRCODE='22023'; END IF;
  UPDATE rewards.scoring_rules SET enabled=p_enabled WHERE id=p_rule_id;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(actor,'rule.enabled','scoring_rule',p_rule_id,btrim(p_reason),jsonb_build_object('before',current_enabled,'after',p_enabled));
  RETURN p_enabled;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_set_scoring_rule_enabled(uuid,boolean,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_set_scoring_rule_enabled(uuid,boolean,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.rewards_set_membership_tier_enabled(
 p_tier_id uuid,p_enabled boolean,p_reason text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; current_enabled boolean; tier_threshold bigint;
BEGIN
  PERFORM rewards.require_manager_permission(actor,'rules.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing tiers' USING ERRCODE='55000'; END IF;
  IF p_tier_id IS NULL OR p_enabled IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500 THEN RAISE EXCEPTION 'Invalid tier toggle' USING ERRCODE='22023'; END IF;
  SELECT enabled,threshold INTO STRICT current_enabled,tier_threshold FROM rewards.membership_tiers WHERE id=p_tier_id FOR UPDATE;
  IF p_enabled AND EXISTS(SELECT 1 FROM rewards.membership_tiers WHERE enabled AND threshold=tier_threshold AND id<>p_tier_id)
  THEN RAISE EXCEPTION 'Another enabled tier has the same threshold' USING ERRCODE='23505'; END IF;
  UPDATE rewards.membership_tiers SET enabled=p_enabled WHERE id=p_tier_id;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(actor,'tier.enabled','membership_tier',p_tier_id,btrim(p_reason),jsonb_build_object('before',current_enabled,'after',p_enabled,'threshold',tier_threshold));
  RETURN p_enabled;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_set_membership_tier_enabled(uuid,boolean,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_set_membership_tier_enabled(uuid,boolean,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.rewards_set_catalog_enabled(
 p_reward_id uuid,p_enabled boolean,p_reason text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; current_enabled boolean; r rewards.reward_catalog%ROWTYPE; used bigint;
BEGIN
  PERFORM rewards.require_manager_permission(actor,'catalog.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before changing rewards' USING ERRCODE='55000'; END IF;
  IF p_reward_id IS NULL OR p_enabled IS NULL OR nullif(btrim(p_reason),'') IS NULL OR length(p_reason)>500 THEN RAISE EXCEPTION 'Invalid reward toggle' USING ERRCODE='22023'; END IF;
  SELECT * INTO STRICT r FROM rewards.reward_catalog WHERE id=p_reward_id FOR UPDATE;
  current_enabled:=r.enabled;
  SELECT count(*) INTO used FROM rewards.reward_requests WHERE reward_id=p_reward_id AND status IN ('pending','approved','delivered');
  IF p_enabled AND (r.points_required<=0 OR r.stock_total<=used OR r.per_player_limit IS NULL OR r.per_player_limit<=0
    OR r.unit_cost IS NULL OR r.unit_cost<0 OR r.currency IS NULL OR r.currency !~ '^[A-Z]{3}$' OR r.currency='XXX'
    OR r.delivery_method IS DISTINCT FROM 'manual' OR (r.ends_at IS NOT NULL AND r.starts_at IS NOT NULL AND r.ends_at<=r.starts_at))
  THEN RAISE EXCEPTION 'Reward configuration is incomplete or unavailable' USING ERRCODE='22023'; END IF;
  UPDATE rewards.reward_catalog SET enabled=p_enabled WHERE id=p_reward_id;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  VALUES(actor,'catalog.enabled','reward_catalog',p_reward_id,btrim(p_reason),jsonb_build_object('before',current_enabled,'after',p_enabled));
  RETURN p_enabled;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_set_catalog_enabled(uuid,boolean,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_set_catalog_enabled(uuid,boolean,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.rewards_set_catalog_details(
 p_id uuid,p_name text,p_description text,p_image_ref text,p_points bigint,p_stock integer,p_limit integer,
 p_starts_at timestamptz,p_ends_at timestamptz,p_cost numeric,p_currency text,p_reason text
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor(); mode_now text; rid uuid; before_row jsonb;
BEGIN
  PERFORM rewards.require_manager_permission(actor,'catalog.manage');
  SELECT mode INTO STRICT mode_now FROM rewards.system_settings WHERE id=1 FOR SHARE;
  IF mode_now IS DISTINCT FROM 'paused' THEN RAISE EXCEPTION 'Pause the club before editing rewards' USING ERRCODE='55000'; END IF;
  IF p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 120 OR (p_description IS NOT NULL AND length(p_description)>1000)
    OR (p_image_ref IS NOT NULL AND length(p_image_ref)>500) OR (p_starts_at IS NOT NULL AND p_ends_at IS NOT NULL AND p_ends_at<=p_starts_at)
  THEN RAISE EXCEPTION 'Invalid reward details' USING ERRCODE='22023'; END IF;
  IF p_id IS NOT NULL THEN SELECT to_jsonb(c) INTO before_row FROM rewards.reward_catalog c WHERE c.id=p_id FOR UPDATE; END IF;
  rid:=rewards.set_catalog_candidate(actor,p_id,p_name,p_points,p_stock,p_limit,p_cost,p_currency,p_reason);
  UPDATE rewards.reward_catalog SET description=p_description,image_ref=p_image_ref,starts_at=p_starts_at,ends_at=p_ends_at
   WHERE id=rid;
  INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
  SELECT actor,'catalog.details','reward_catalog',rid,btrim(p_reason),jsonb_build_object('before',before_row,'after',to_jsonb(c))
  FROM rewards.reward_catalog c WHERE c.id=rid;
  RETURN rid;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_set_catalog_details(uuid,text,text,text,bigint,integer,integer,timestamptz,timestamptz,numeric,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_set_catalog_details(uuid,text,text,text,bigint,integer,integer,timestamptz,timestamptz,numeric,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.rewards_manager_report_reconciliation(p_limit integer DEFAULT 50,p_offset integer DEFAULT 0)
RETURNS TABLE(report_id uuid,archive_date text,received_at timestamptz,declared_count integer,actual_count integer,unique_count bigint,
 status text,attempts integer,last_run_at timestamptz,error_state text,result jsonb,attempt_history jsonb,event_count bigint,
 eligible_count bigint,review_count bigint,rejected_count bigint,credited_transactions bigint,credited_points bigint,
 available_delta bigint,affected_players bigint,wallet_invariant_failures bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $fn$
DECLARE actor uuid:=rewards.current_actor();
BEGIN
  PERFORM rewards.require_manager_permission(actor,'activity.review');
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid pagination' USING ERRCODE='22023'; END IF;
  RETURN QUERY
  SELECT r.id,r.archive_date,r.received_at,r.declared_count,coalesce(cardinality(r.plato_ids),0)::integer,
    (SELECT count(DISTINCT lower(btrim(u.plato_id))) FROM unnest(r.plato_ids) AS u(plato_id)),
    j.status,j.attempts,j.last_run_at,
    CASE WHEN j.error_state ~ '^[0-9A-Z]{5}$' THEN j.error_state ELSE NULL END,j.result,
    coalesce((SELECT jsonb_agg(jsonb_build_object('attempt_no',a.attempt_no,'status',a.status,'run_at',a.run_at,'error_state',
      CASE WHEN a.error_state ~ '^[0-9A-Z]{5}$' THEN a.error_state ELSE NULL END,'result',a.result) ORDER BY a.attempt_no)
      FROM rewards.report_attempt_history a WHERE a.report_id=r.id),'[]'::jsonb),
    (SELECT count(*) FROM rewards.activity_events e WHERE e.source_ref=r.id::text AND e.event_type='daily_activity'),
    (SELECT count(*) FROM rewards.activity_events e WHERE e.source_ref=r.id::text AND e.event_type='daily_activity' AND e.status='eligible'),
    (SELECT count(*) FROM rewards.activity_events e WHERE e.source_ref=r.id::text AND e.event_type='daily_activity' AND e.status='review'),
    (SELECT count(*) FROM rewards.activity_events e WHERE e.source_ref=r.id::text AND e.event_type='daily_activity' AND e.status='rejected'),
    (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id
      WHERE e.source_ref=r.id::text AND e.event_type='daily_activity'),
    (SELECT coalesce(sum(t.delta_earned),0) FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id
      WHERE e.source_ref=r.id::text AND e.event_type='daily_activity'),
    (SELECT coalesce(sum(t.delta_available),0) FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id
      WHERE e.source_ref=r.id::text AND e.event_type='daily_activity'),
    (SELECT count(DISTINCT e.player_id) FROM rewards.activity_events e WHERE e.source_ref=r.id::text AND e.event_type='daily_activity'),
    (SELECT count(*) FROM (SELECT DISTINCT e.player_id FROM rewards.activity_events e
      WHERE e.source_ref=r.id::text AND e.event_type='daily_activity') p
      LEFT JOIN rewards.wallets w ON w.player_id=p.player_id
      LEFT JOIN LATERAL (SELECT coalesce(sum(t.delta_earned),0) total_earned FROM rewards.point_transactions t WHERE t.player_id=p.player_id) l ON true
      WHERE w.player_id IS NULL OR w.lifetime_earned<>w.available+w.reserved+w.spent OR w.lifetime_earned<>l.total_earned)
  FROM public.plato_land_active_ids_reports r
  LEFT JOIN rewards.report_job_runs j ON j.report_id=r.id
  ORDER BY r.received_at DESC,r.id
  LIMIT p_limit OFFSET p_offset;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_manager_report_reconciliation(integer,integer) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_manager_report_reconciliation(integer,integer) TO authenticated;
