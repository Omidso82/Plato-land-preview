BEGIN;
-- Restore exact previously deployed selection; no stored data is changed.
CREATE OR REPLACE FUNCTION public.rewards_challenge_spin(p_token uuid, p_expected_attempt integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE me uuid:=rewards.cm154_require_member(); prev rewards.admin_challenge_matches%ROWTYPE; prior rewards.admin_challenge_matches%ROWTYPE; a record; m record; g jsonb; e uuid; tx uuid; result uuid:=gen_random_uuid(); ex uuid;
BEGIN
 IF p_token IS NULL OR p_expected_attempt IS NULL OR p_expected_attempt NOT IN (1,2) THEN RAISE EXCEPTION 'invalid_spin'; END IF;
 PERFORM rewards.ac_lock();
 SELECT * INTO prior FROM rewards.admin_challenge_matches WHERE token=p_token;
 IF FOUND THEN IF prior.member_id<>me OR prior.attempt<>p_expected_attempt THEN RAISE EXCEPTION 'invalid_spin'; END IF; RETURN prior.id; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.admin_challenge_settings WHERE id AND enabled AND admin_win_mode<>'unset') THEN RAISE EXCEPTION 'challenge_closed'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.admin_challenge_admins WHERE player_id=me AND enabled) THEN RAISE EXCEPTION 'admin_cannot_spin'; END IF;
 SELECT * INTO prev FROM rewards.admin_challenge_matches WHERE member_id=me AND day=rewards.ac_day() AND state<>'rerolled';
 IF p_expected_attempt=1 THEN IF FOUND THEN RAISE EXCEPTION 'already_spun'; END IF;
 ELSE IF NOT FOUND OR prev.attempt<>1 OR prev.state<>'reserved' THEN RAISE EXCEPTION 'reroll_unavailable'; END IF; ex:=prev.admin_id; END IF;
 SELECT * INTO a FROM rewards.ac_candidates(me,ex) ORDER BY random() LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'no_capacity'; END IF;
 SELECT value INTO g FROM jsonb_array_elements(a.games) ORDER BY random() LIMIT 1;
 SELECT * INTO STRICT m FROM rewards.cm154_members() WHERE member_id=me;
 IF p_expected_attempt=2 THEN
   IF (SELECT available FROM rewards.wallets WHERE player_id=me FOR UPDATE)<2 THEN RAISE EXCEPTION 'insufficient_points'; END IF;
   e:=rewards.ac_history_event(me,result,rewards.ac_day(),'admin_challenge_reroll','چرخش دوم چالش ادمین‌ها','مصرف ۲ امتیاز باشگاه');
   tx:=rewards.post_delta(me,'admin-challenge:reroll:'||result,0,-2,0,2,'چرخش دوم چالش ادمین‌ها',rewards.current_actor(),e,NULL);
   UPDATE rewards.admin_challenge_matches SET state='rerolled' WHERE id=prev.id;
   PERFORM rewards.ac_expire(); PERFORM rewards.ac_streak(prev.admin_id,'admin');
 END IF;
 INSERT INTO rewards.admin_challenge_matches(id,token,day,member_id,admin_id,attempt,admin_win_mode,slot,game,rules,member_name,member_plato,admin_name,admin_plato,charge_tx)
 VALUES(result,p_token,rewards.ac_day(),me,a.player_id,p_expected_attempt,(SELECT admin_win_mode FROM rewards.admin_challenge_settings WHERE id),a.slot,g->>'name',g->>'rules',m.display_name,m.plato_id,a.display_name,a.plato_id,tx);
 RETURN result;
END $function$;
COMMIT;
