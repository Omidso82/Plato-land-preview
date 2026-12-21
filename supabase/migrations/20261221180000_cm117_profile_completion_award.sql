-- CM117: owner-approved one-time verified profile completion reward.
-- No auth/profile trigger changes, new public RPC, wallet edits, or new grants.
-- Activation of the scheduled internal worker and initial award are a separate
-- owner-authorized monitored maintenance transaction (see ops/rewards/CM117-ACTIVATE.sql).

INSERT INTO rewards.scoring_rules(id,rule_key,enabled)
VALUES(gen_random_uuid(),'profile_completion',true);
INSERT INTO rewards.scoring_rule_versions(id,rule_id,version,points,frequency,conditions,effective_from)
SELECT gen_random_uuid(),id,1,10,'once','{}'::jsonb,clock_timestamp()
FROM rewards.scoring_rules WHERE rule_key='profile_completion';

-- Exact canonical ID cannot receive a second award via a different member.
CREATE UNIQUE INDEX cm117_profile_completion_source_once
ON rewards.activity_events(source_ref)
WHERE event_type='profile_completion';

CREATE FUNCTION private.cm117_reconcile_profile_completion(p_limit integer DEFAULT 100)
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
 v_rule rewards.scoring_rules%ROWTYPE;
 v_version rewards.scoring_rule_versions%ROWTYPE;
 v_now timestamptz;
 v_target record;
 v_event uuid;
 v_count integer:=0;
BEGIN
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN
   RAISE EXCEPTION 'Invalid batch limit' USING ERRCODE='22023';
 END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('cm117.profile_completion',0)) THEN RETURN 0; END IF;
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 v_now:=clock_timestamp();
 SELECT * INTO v_rule FROM rewards.scoring_rules WHERE rule_key='profile_completion' AND enabled FOR SHARE;
 IF NOT FOUND THEN RETURN 0; END IF;
 SELECT * INTO STRICT v_version FROM rewards.scoring_rule_versions
 WHERE rule_id=v_rule.id AND effective_from<=v_now AND (effective_until IS NULL OR effective_until>v_now) FOR SHARE;
 IF v_version.frequency IS DISTINCT FROM 'once' OR v_version.points IS DISTINCT FROM 10::bigint
 OR v_version.conditions IS DISTINCT FROM '{}'::jsonb OR v_version.cap IS NOT NULL
 OR v_version.daily_cap IS NOT NULL OR v_version.weekly_cap IS NOT NULL OR v_version.monthly_cap IS NOT NULL
 THEN RAISE EXCEPTION 'Unsupported profile completion rule'; END IF;
 -- Current authoritative profile + confirmed account + verified current link + active member.
 -- Skip concurrently changing profiles/identities/wallets; the next scheduled pass retries.
 FOR v_target IN
   SELECT m.id player_id,l.normalized_id,f.created_at
   FROM public.profiles f
   JOIN rewards.players m ON m.auth_user_id=f.id AND m.status='active'
   JOIN rewards.auth_account_projection a ON a.id=f.id
   JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=f.id
   JOIN rewards.wallets w ON w.player_id=m.id
   WHERE a.email_confirmed_at IS NOT NULL AND a.email_confirmed_at<=v_now
     AND a.created_at<=v_now AND a.deleted_at IS NULL
     AND (a.banned_until IS NULL OR a.banned_until<=v_now)
     AND f.created_at<=v_now AND nullif(btrim(f.display_name),'') IS NOT NULL
     AND l.valid_until IS NULL AND l.valid_from<=v_now AND l.verified_at<=v_now
     AND l.normalized_id=lower(regexp_replace(btrim(f.plato_id),'^@',''))
     AND l.normalized_id~'^[a-z0-9_-]{1,80}$'
     AND NOT EXISTS(SELECT 1 FROM rewards.activity_events e WHERE e.event_type='profile_completion'
       AND (e.player_id=m.id OR e.source_ref='profile-completion:'||l.normalized_id))
     AND NOT EXISTS(SELECT 1 FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id
       WHERE t.player_id=m.id AND v.rule_id=v_rule.id)
   ORDER BY m.id
   LIMIT p_limit
   FOR UPDATE OF w SKIP LOCKED FOR SHARE OF f,m,a,l SKIP LOCKED
 LOOP
   v_event:=NULL;
   INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,source_ref,status)
   VALUES(v_target.player_id,'profile_completion','first-valid-profile',clock_timestamp(),'profile-completion:'||v_target.normalized_id,'eligible')
   ON CONFLICT DO NOTHING RETURNING id INTO v_event;
   IF v_event IS NULL THEN CONTINUE; END IF;
   INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title,public_note)
   VALUES(v_event,v_target.player_id,'ساخت پروفایل معتبر','امتیاز یک‌باره ساخت پروفایل؛ تاریخ ایجاد پروفایل (میلادی، تهران): '||to_char(v_target.created_at AT TIME ZONE 'Asia/Tehran','YYYY-MM-DD'));
   PERFORM rewards.post_delta(v_target.player_id,'cm117-profile:'||v_event,v_version.points,v_version.points,0,0,'profile_completion',NULL,v_event,v_version.id);
   v_count:=v_count+1;
 END LOOP;
 RETURN v_count;
END $function$;

REVOKE ALL ON FUNCTION private.cm117_reconcile_profile_completion(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm117_reconcile_profile_completion(integer) TO postgres;
