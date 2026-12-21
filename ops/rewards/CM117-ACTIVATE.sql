-- CM117 monitored Production activation. Execute only after approved migration,
-- fresh SEC015 capture/recovery, exact candidate CI, and direct read-only preflight.
-- Explicitly run the same transaction with ROLLBACK first. Never fabricate profiles.
-- This job uses the EXISTING pg_cron extension; no auth trigger/external service.
DO $cm117$
DECLARE v_actor uuid; v_n integer; v_pending integer; v_before bigint; v_after bigint;
BEGIN
 SELECT user_id INTO STRICT v_actor FROM public.user_roles WHERE role='owner';
 IF NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection a WHERE a.id=v_actor AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())) THEN RAISE EXCEPTION 'No verified authorizing owner'; END IF;
 IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club inactive'; END IF;
 IF EXISTS(SELECT 1 FROM cron.job WHERE jobname='rewards_profile_completion_cm117') OR EXISTS(SELECT 1 FROM rewards.activity_events WHERE event_type='profile_completion') THEN RAISE EXCEPTION 'Already activated: review rather than replay'; END IF;
 IF (SELECT count(*) FROM rewards.scoring_rules r JOIN rewards.scoring_rule_versions v ON v.rule_id=r.id WHERE r.rule_key='profile_completion' AND r.enabled AND v.points=10 AND v.frequency='once' AND v.effective_until IS NULL AND v.effective_from<=clock_timestamp())<>1 THEN RAISE EXCEPTION 'Rule mismatch'; END IF;
 SELECT count(*) INTO v_pending FROM public.profiles f JOIN rewards.players m ON m.auth_user_id=f.id AND m.status='active' JOIN rewards.auth_account_projection a ON a.id=f.id JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=f.id JOIN rewards.wallets w ON w.player_id=m.id
 WHERE a.email_confirmed_at IS NOT NULL AND a.email_confirmed_at<=clock_timestamp() AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp()) AND a.created_at<=clock_timestamp()
 AND f.created_at<=clock_timestamp() AND nullif(btrim(f.display_name),'') IS NOT NULL AND l.valid_until IS NULL AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp()
 AND l.normalized_id=lower(regexp_replace(btrim(f.plato_id),'^@','')) AND l.normalized_id~'^[a-z0-9_-]{1,80}$';
 IF v_pending<1 OR v_pending>100 THEN RAISE EXCEPTION 'Unexpected candidate scope; review'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.wallets WHERE lifetime_earned<>available+reserved+spent OR available<0) THEN RAISE EXCEPTION 'Preexisting wallet inconsistency'; END IF;
 SELECT count(*) INTO v_before FROM rewards.point_transactions;
 v_n:=private.cm117_reconcile_profile_completion(100);
 SELECT count(*) INTO v_after FROM rewards.point_transactions;
 IF v_n<>v_pending OR v_after-v_before<>v_n OR (SELECT count(*) FROM rewards.point_transactions t JOIN rewards.activity_events e ON e.id=t.event_id WHERE e.event_type='profile_completion' AND t.delta_earned=10 AND t.delta_available=10 AND t.delta_reserved=0 AND t.delta_spent=0)<>v_n THEN RAISE EXCEPTION 'Backfill count/credit mismatch; rollback and recheck'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.wallets WHERE lifetime_earned<>available+reserved+spent OR available<0) THEN RAISE EXCEPTION 'Wallet mismatch'; END IF;
 PERFORM cron.schedule('rewards_profile_completion_cm117','* * * * *','SELECT private.cm117_reconcile_profile_completion(100);');
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(v_actor,'cm117.profile_completion.activate','scoring_rule','Owner approved 10 points once per eligible current and future verified profile',jsonb_build_object('issue',21,'existing_profiles_awarded',v_n,'points',v_n*10,'executor','authorized_database_maintenance','schedule','* * * * *','no_retroactive_nonprofile_activities',true));
END
$cm117$;
