BEGIN;
-- R119 follow-up: owner approved daily admin award cap and 10-pip monthly prize, 2026-12-29.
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
ALTER TABLE rewards.admin_challenge_settings DROP CONSTRAINT admin_challenge_settings_admin_win_mode_check,
 ADD CONSTRAINT admin_challenge_settings_admin_win_mode_check CHECK(admin_win_mode='daily_win') NOT VALID;
ALTER TABLE rewards.admin_challenge_matches DROP CONSTRAINT admin_challenge_matches_admin_win_mode_check,
 ADD CONSTRAINT admin_challenge_matches_admin_win_mode_check CHECK(admin_win_mode='daily_win');
CREATE UNIQUE INDEX admin_challenge_one_admin_award_per_day
 ON rewards.admin_challenge_matches(admin_id,day)
 WHERE state='settled' AND winner='admin' AND award_tx IS NOT NULL;
ALTER TABLE rewards.admin_challenge_settings ALTER COLUMN admin_win_mode SET DEFAULT 'daily_win',
 ALTER COLUMN monthly_prize_pip SET DEFAULT 10;
UPDATE rewards.admin_challenge_settings SET admin_win_mode='daily_win',monthly_prize_pip=10,updated_at=clock_timestamp() WHERE id;
ALTER TABLE rewards.admin_challenge_settings VALIDATE CONSTRAINT admin_challenge_settings_admin_win_mode_check;
INSERT INTO rewards.audit_logs(action,entity_type,reason,details) VALUES('admin_challenge.rule_migration','admin_challenge','تصمیم تأییدشده مالک؛ سقف روزانه ادمین و جایزه ماهانه',jsonb_build_object('enabled',false,'admin_win_mode','daily_win','monthly_prize_pip',10,'effective_date','2026-12-29'));
CREATE OR REPLACE FUNCTION rewards.ac_streak(p_player uuid,p_role text) RETURNS void LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE s rewards.admin_challenge_streaks%ROWTYPE; r record; last date; n integer:=0; best integer:=0; cycle date; tier text; amt int;
BEGIN
 IF p_role NOT IN ('member','admin') OR p_role IS NULL THEN RAISE EXCEPTION 'invalid_role'; END IF;
 SELECT * INTO s FROM rewards.admin_challenge_streaks WHERE player_id=p_player AND role=p_role;
 IF FOUND THEN last:=s.last_day;n:=s.length;best:=s.best;cycle:=s.cycle_start; END IF;
 FOR r IN
   SELECT day,
     coalesce(bool_or(state='settled' AND winner=p_role),false) AS won,
     bool_or(state NOT IN ('settled','void','expired')) AS pending
   FROM rewards.admin_challenge_matches
   WHERE state<>'rerolled' AND (last IS NULL OR day>last)
     AND ((p_role='admin' AND admin_id=p_player) OR (p_role='member' AND member_id=p_player))
   GROUP BY day ORDER BY day
 LOOP
   -- A confirmed admin win makes the date successful immediately. Without a win,
   -- today remains open for later games; a past day with pending results is unresolved.
   IF NOT r.won AND (r.pending OR (p_role='admin' AND r.day>=rewards.ac_day())) THEN EXIT; END IF;
   IF last IS NULL OR r.day<>last+1 OR n=7 THEN n:=0;cycle:=NULL; END IF;
   IF r.won THEN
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
 eligible:=p_winner='member' OR (p_winner='admin' AND mode='daily_win' AND NOT EXISTS (
   SELECT 1 FROM rewards.admin_challenge_matches x
   WHERE x.admin_id=r.admin_id AND x.day=r.day AND x.state='settled' AND x.winner='admin' AND x.award_tx IS NOT NULL
 ));
 IF mode<>'daily_win' THEN RAISE EXCEPTION 'invalid_admin_win_mode'; END IF;
 IF eligible THEN
  e:=rewards.ac_history_event(player,r.id,r.day,'challenge_award','برد چالش ادمین‌ها',r.game);
  tx:=rewards.post_delta(player,CASE WHEN p_winner='admin' THEN 'admin-challenge:admin-day:'||r.admin_id||':'||r.day ELSE 'admin-challenge:win:'||r.id END,5,5,0,0,'برد چالش ادمین‌ها',rewards.current_actor(),e,NULL);
 END IF;
 UPDATE rewards.admin_challenge_matches SET state='settled',winner=p_winner,decision_reason=p_reason,settled_at=clock_timestamp(),award_tx=tx WHERE id=r.id;
 PERFORM rewards.ac_expire(); PERFORM rewards.ac_streak(r.member_id,'member'); PERFORM rewards.ac_streak(r.admin_id,'admin');
END $$;

CREATE OR REPLACE FUNCTION public.rewards_challenge_owner_config(p_enabled boolean,p_mode text,p_monthly_pip integer) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); BEGIN
 IF p_enabled IS NULL OR p_mode IS NULL OR p_mode<>'daily_win' OR p_monthly_pip IS NULL OR p_monthly_pip NOT BETWEEN 0 AND 1000 THEN RAISE EXCEPTION 'invalid_config'; END IF;
 -- Pausing must be possible even when the club is paused.
 IF p_enabled THEN PERFORM rewards.ac_lock(); IF NOT EXISTS(SELECT 1 FROM rewards.ac_candidates(NULL)) THEN RAISE EXCEPTION 'configure_admins_first'; END IF;
 ELSE PERFORM pg_advisory_xact_lock(hashtextextended('rewards.admin_challenge.v1',0)); END IF;
 UPDATE rewards.admin_challenge_settings SET enabled=p_enabled,admin_win_mode=p_mode,monthly_prize_pip=p_monthly_pip,updated_at=clock_timestamp() WHERE id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,reason,details) VALUES(actor,'admin_challenge.config','admin_challenge','تنظیمات چالش',jsonb_build_object('enabled',p_enabled,'admin_win_mode',p_mode,'monthly_prize_pip',p_monthly_pip));
END $$;

NOTIFY pgrst,'reload schema';
COMMIT;