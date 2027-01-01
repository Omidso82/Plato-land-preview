BEGIN;
-- Balanced random selection only; existing owner, ACL, lock, debit and records remain unchanged.
CREATE OR REPLACE FUNCTION public.rewards_challenge_spin(p_token uuid, p_expected_attempt integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE me uuid:=rewards.cm154_require_member(); prev rewards.admin_challenge_matches%ROWTYPE; prior rewards.admin_challenge_matches%ROWTYPE; a record; m record; g jsonb; e uuid; tx uuid; result uuid:=gen_random_uuid(); ex uuid; last_admin uuid; last_game text;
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
 -- The last visible assignment, not a void or replaced spin, is history for variety.
 SELECT hist.admin_id,hist.game INTO last_admin,last_game
 FROM rewards.admin_challenge_matches hist
 WHERE hist.member_id=me AND hist.day<rewards.ac_day()
   AND hist.state NOT IN ('void','rerolled')
 ORDER BY hist.day DESC,hist.attempt DESC LIMIT 1;

 -- Prefer a different reroll game, then a different previous opponent, then
 -- a different previous game. If no such pair exists, fall back to the best
 -- remaining tier. A paid reroll still strictly excludes the current admin.
 -- Weight admins (not pairs) by squared unfilled capacity proportion, keeping
 -- a nonzero chance for each admin in the best tier. Pick their game uniformly.
 WITH eligible AS MATERIALIZED (
   SELECT * FROM rewards.ac_candidates(me,ex)
 ), pairs AS MATERIALIZED (
   SELECT c.*, opt.value AS option_game,
     CASE WHEN p_expected_attempt=2 AND opt.value->>'name'=prev.game THEN 1 ELSE 0 END AS reroll_repeat,
     CASE WHEN c.player_id=last_admin THEN 1 ELSE 0 END AS admin_repeat,
     CASE WHEN opt.value->>'name'=last_game THEN 1 ELSE 0 END AS game_repeat
   FROM eligible c CROSS JOIN LATERAL jsonb_array_elements(c.games) opt(value)
 ), best AS (
   SELECT reroll_repeat,admin_repeat,game_repeat FROM pairs
   ORDER BY reroll_repeat,admin_repeat,game_repeat LIMIT 1
 ), best_options AS MATERIALIZED (
   SELECT p.* FROM pairs p JOIN best b USING(reroll_repeat,admin_repeat,game_repeat)
 ), admins AS (
   SELECT DISTINCT player_id,capacity,used FROM best_options
 ), chosen AS (
   SELECT player_id FROM admins
   ORDER BY -ln(1.0-random()) / power((capacity-used)::double precision/capacity,2)
   LIMIT 1
 )
 SELECT o.* INTO a FROM best_options o JOIN chosen w USING(player_id)
 ORDER BY random() LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'no_capacity'; END IF;
 g:=a.option_game;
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
