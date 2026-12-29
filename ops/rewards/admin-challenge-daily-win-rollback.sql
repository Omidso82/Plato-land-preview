BEGIN;
-- Pre-activation rollback only; do not run after any challenge activity.
-- Safety: apply only before any real challenge history, while feature is disabled.
SELECT pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0));
DO $$ BEGIN
 IF (SELECT enabled FROM rewards.admin_challenge_settings WHERE id) IS DISTINCT FROM false
 OR EXISTS(SELECT 1 FROM rewards.admin_challenge_matches)
 OR EXISTS(SELECT 1 FROM rewards.admin_challenge_streaks)
 OR EXISTS(SELECT 1 FROM rewards.admin_challenge_prizes)
 OR EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key LIKE 'admin-challenge:%')
 THEN RAISE EXCEPTION 'daily_win_migration_requires_disabled_empty_challenge'; END IF;
END $$;
DROP INDEX rewards.admin_challenge_one_admin_award_per_day;
ALTER TABLE rewards.admin_challenge_settings DROP CONSTRAINT admin_challenge_settings_admin_win_mode_check,
 ADD CONSTRAINT admin_challenge_settings_admin_win_mode_check CHECK(admin_win_mode IN ('unset','every_win','first_match')) NOT VALID;
ALTER TABLE rewards.admin_challenge_matches DROP CONSTRAINT admin_challenge_matches_admin_win_mode_check,
 ADD CONSTRAINT admin_challenge_matches_admin_win_mode_check CHECK(admin_win_mode IN ('every_win','first_match'));
ALTER TABLE rewards.admin_challenge_settings ALTER COLUMN admin_win_mode SET DEFAULT 'unset', ALTER COLUMN monthly_prize_pip SET DEFAULT 0;
UPDATE rewards.admin_challenge_settings SET admin_win_mode='unset',monthly_prize_pip=0,updated_at=clock_timestamp() WHERE id;
ALTER TABLE rewards.admin_challenge_settings VALIDATE CONSTRAINT admin_challenge_settings_admin_win_mode_check;
CREATE OR REPLACE FUNCTION rewards.ac_streak(p_player uuid,p_role text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE s rewards.admin_challenge_streaks%ROWTYPE; r record; last date; n integer:=0; best integer:=0; cycle date; tier text; amt int; e uuid; tx uuid;
BEGIN
 SELECT * INTO s FROM rewards.admin_challenge_streaks WHERE player_id=p_player AND role=p_role;
 IF FOUND THEN last:=s.last_day;n:=s.length;best:=s.best;cycle:=s.cycle_start; END IF;
 FOR r IN SELECT DISTINCT ON (day) day,state,winner,id,game,admin_win_mode,award_tx FROM rewards.admin_challenge_matches
   WHERE state<>'rerolled' AND (last IS NULL OR day>last) AND ((p_role='admin' AND admin_id=p_player) OR (p_role='member' AND member_id=p_player))
   ORDER BY day,created_at,id LOOP
   IF r.state NOT IN ('settled','void','expired') THEN EXIT; END IF;
   IF last IS NULL OR r.day<>last+1 OR n=7 THEN n:=0;cycle:=NULL; END IF;
   IF r.state='settled' AND r.winner=p_role THEN
     IF p_role='admin' AND r.admin_win_mode='first_match' AND r.award_tx IS NULL THEN
       IF NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=p_player) THEN RAISE EXCEPTION 'ineligible_winner'; END IF;
       e:=rewards.ac_history_event(p_player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
       tx:=rewards.post_delta(p_player,'admin-challenge:win:'||r.id,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
       UPDATE rewards.admin_challenge_matches SET award_tx=tx WHERE id=r.id;
     END IF;
     IF n=0 THEN cycle:=r.day; END IF; n:=n+1; best:=greatest(best,n);
     tier:=CASE n WHEN 3 THEN 'bronze' WHEN 5 THEN 'silver' WHEN 7 THEN 'gold' END;
     amt:=CASE n WHEN 3 THEN 1 WHEN 5 THEN 1 WHEN 7 THEN 3 END;
     IF tier IS NOT NULL THEN INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip) VALUES(p_player,p_role,tier,cycle,r.day,amt) ON CONFLICT DO NOTHING; END IF;
   ELSE n:=0;cycle:=NULL; END IF;
   last:=r.day;
   INSERT INTO rewards.admin_challenge_streaks VALUES(p_player,p_role,last,cycle,n,best)
   ON CONFLICT(player_id,role) DO UPDATE SET last_day=excluded.last_day,cycle_start=excluded.cycle_start,length=excluded.length,best=excluded.best;
 END LOOP;
END $$;
CREATE OR REPLACE FUNCTION rewards.ac_settle(p_match uuid,p_winner text,p_reason text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; player uuid; e uuid; tx uuid; mode text; eligible boolean;
BEGIN
 SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF r.state NOT IN ('submitted','disputed') OR p_winner IS NULL OR p_winner NOT IN ('member','admin') THEN RAISE EXCEPTION 'invalid_result'; END IF;
 player:=CASE p_winner WHEN 'member' THEN r.member_id ELSE r.admin_id END;
 IF NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=player) THEN RAISE EXCEPTION 'ineligible_winner'; END IF;
 mode:=r.admin_win_mode;
 eligible:=p_winner='member' OR mode='every_win';
 IF eligible THEN
  e:=rewards.ac_history_event(player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
  tx:=rewards.post_delta(player,'admin-challenge:win:'||r.id,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
 END IF;
 UPDATE rewards.admin_challenge_matches SET state='settled',winner=p_winner,decision_reason=p_reason,settled_at=clock_timestamp(),award_tx=tx WHERE id=r.id;
 PERFORM rewards.ac_expire(); PERFORM rewards.ac_streak(r.member_id,'member'); PERFORM rewards.ac_streak(r.admin_id,'admin');
END $$;
CREATE OR REPLACE FUNCTION public.rewards_challenge_owner_config(p_enabled boolean,p_mode text,p_monthly_pip integer) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); BEGIN
 IF p_enabled IS NULL OR p_mode IS NULL OR p_mode NOT IN ('every_win','first_match','unset') OR p_monthly_pip IS NULL OR p_monthly_pip NOT BETWEEN 0 AND 1000 THEN RAISE EXCEPTION 'invalid_config'; END IF;
 -- Pausing must be possible even when the club is paused.
 IF p_enabled THEN PERFORM rewards.ac_lock(); IF p_mode='unset' OR NOT EXISTS(SELECT 1 FROM rewards.ac_candidates(NULL)) THEN RAISE EXCEPTION 'configure_admins_first'; END IF;
 ELSE PERFORM pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0)); END IF;
 UPDATE rewards.admin_challenge_settings SET enabled=p_enabled,admin_win_mode=p_mode,monthly_prize_pip=p_monthly_pip,updated_at=clock_timestamp() WHERE id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(actor,'admin_challenge.config','admin_challenge','تنظیمات چالش',jsonb_build_object('enabled',p_enabled,'admin_win_mode',p_mode,'monthly_prize_pip',p_monthly_pip));
END $$;
INSERT INTO rewards.audit_logs(action,entity_type,reason,details) VALUES('admin_challenge.rule_rollback','admin_challenge','Pre-activation rollback of daily-win rule',jsonb_build_object('enabled',false,'admin_win_mode','unset','monthly_prize_pip',0));
NOTIFY pgrst,'reload schema';
COMMIT;
