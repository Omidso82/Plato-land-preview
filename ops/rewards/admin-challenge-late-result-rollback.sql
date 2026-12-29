BEGIN;
CREATE OR REPLACE FUNCTION public.rewards_challenge_action(p_match uuid,p_action text,p_winner text DEFAULT NULL,p_score text DEFAULT NULL,p_note text DEFAULT NULL) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; me uuid; owner_actor uuid; owner_action boolean:=p_action IN ('resolve','void');
BEGIN
 IF p_match IS NULL OR p_action IS NULL OR length(coalesce(p_score,''))>100 OR length(coalesce(p_note,''))>500 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 IF owner_action THEN owner_actor:=rewards.cm154_require_owner(); ELSE me:=rewards.cm154_require_member(); END IF;
 PERFORM rewards.ac_lock(); SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF NOT owner_action AND (me IS DISTINCT FROM r.admin_id OR p_action IN ('confirm','dispute')) THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF;
 IF p_action='start' AND r.state='reserved' AND r.day=rewards.ac_day() THEN
  UPDATE rewards.admin_challenge_matches SET state='started',started_at=clock_timestamp() WHERE id=r.id;
 ELSIF p_action='submit' AND me=r.admin_id AND r.state IN ('reserved','started','submitted') AND r.day=rewards.ac_day() AND p_winner IN ('admin','member') AND length(btrim(coalesce(p_score,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='submitted',winner=p_winner,score=btrim(p_score),submitted_at=clock_timestamp() WHERE id=r.id;
  PERFORM rewards.ac_settle(r.id,p_winner,NULL);
 ELSIF p_action='resolve' AND r.state IN ('submitted','disputed') AND p_winner IN ('admin','member') AND length(btrim(coalesce(p_note,'')))>0 AND length(btrim(coalesce(p_score,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET score=btrim(p_score) WHERE id=r.id; PERFORM rewards.ac_settle(r.id,p_winner,btrim(p_note));
 ELSIF p_action='void' AND r.state IN ('reserved','started','submitted','disputed','expired') AND length(btrim(coalesce(p_note,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='void',decision_reason=btrim(p_note) WHERE id=r.id;
  PERFORM rewards.ac_expire();PERFORM rewards.ac_streak(r.member_id,'member');PERFORM rewards.ac_streak(r.admin_id,'admin');
 ELSE RAISE EXCEPTION 'invalid_state'; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(rewards.current_actor(),'admin_challenge.'||p_action,'admin_challenge_match',r.id,CASE WHEN owner_action THEN btrim(p_note) ELSE p_action END);
 RETURN (SELECT state FROM rewards.admin_challenge_matches WHERE id=r.id);
END $$;

CREATE OR REPLACE FUNCTION public.rewards_challenge_results_state(p_day date DEFAULT NULL,p_offset integer DEFAULT 0,p_filter text DEFAULT 'all') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE me uuid:=rewards.ac_require_result_operator(); today date:=rewards.ac_day(); d date:=coalesce(p_day,today);
BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 OR p_filter IS NULL OR p_filter NOT IN ('all','awaiting','submitted','settled','other') OR d>today THEN RAISE EXCEPTION 'invalid_action'; END IF;
 RETURN jsonb_build_object('day',today,'selected_day',d,'matches',coalesce((
 SELECT jsonb_agg((rewards.ac_match_json(q.m)-'note'-'decision_reason')||jsonb_build_object('can_submit',q.member_id<>me AND q.day=today AND q.state IN ('reserved','started','submitted')) ORDER BY q.created_at,q.id)
 FROM (SELECT x AS m,x.member_id,x.day,x.state,x.created_at,x.id FROM rewards.admin_challenge_matches x WHERE x.day=d AND (
 p_filter='all' OR (p_filter='awaiting' AND x.day=today AND x.state IN ('reserved','started','submitted')) OR (p_filter='submitted' AND (x.state='disputed' OR (x.state='submitted' AND x.day<today))) OR (p_filter='settled' AND x.state='settled') OR (p_filter='other' AND (x.state IN ('void','expired','rerolled') OR (x.day<today AND x.state IN ('reserved','started'))))) ORDER BY x.created_at,x.id LIMIT 51 OFFSET p_offset) q),'[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.rewards_challenge_results_submit(p_match uuid,p_winner text,p_score text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE me uuid:=rewards.ac_require_result_operator(); r rewards.admin_challenge_matches%ROWTYPE;
BEGIN
 IF p_match IS NULL OR p_winner IS NULL OR p_winner NOT IN ('member','admin') OR length(btrim(coalesce(p_score,''))) NOT BETWEEN 1 AND 100 OR length(coalesce(p_score,''))>100 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 PERFORM rewards.ac_lock();
 SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF r.member_id=me THEN RAISE EXCEPTION 'results_own_member_denied' USING ERRCODE='42501'; END IF;
 IF r.state NOT IN ('reserved','started','submitted') OR r.day<>rewards.ac_day() THEN RAISE EXCEPTION 'invalid_state'; END IF;
 UPDATE rewards.admin_challenge_matches SET state='submitted',winner=p_winner,score=btrim(p_score),submitted_at=clock_timestamp() WHERE id=r.id;
 PERFORM rewards.ac_settle(r.id,p_winner,NULL);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(rewards.current_actor(),'admin_challenge.delegate_submit','admin_challenge_match',r.id,'Delegated result finalized atomically',jsonb_build_object('winner',p_winner,'score',btrim(p_score)));
 RETURN 'settled';
END $$;
CREATE OR REPLACE FUNCTION rewards.ac_expire()
 RETURNS void
 LANGUAGE sql
 SET search_path TO 'pg_catalog'
AS $function$
 UPDATE rewards.admin_challenge_matches SET state='expired' WHERE day<rewards.ac_day() AND state IN ('reserved','started')
$function$
;
CREATE OR REPLACE FUNCTION rewards.ac_match_json(r rewards.admin_challenge_matches)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT jsonb_build_object('id',r.id,'day',r.day,'attempt',r.attempt,'slot',r.slot,'game',r.game,'rules',r.rules,'state',CASE WHEN r.day<rewards.ac_day() AND r.state IN ('reserved','started') THEN 'expired' ELSE r.state END,'member_name',r.member_name,'member_plato',r.member_plato,'admin_name',r.admin_name,'admin_plato',r.admin_plato,'winner',r.winner,'score',r.score,'note',r.note,'decision_reason',r.decision_reason,'points',CASE WHEN r.award_tx IS NOT NULL THEN 5 ELSE 0 END)
$function$
;
CREATE OR REPLACE FUNCTION public.rewards_challenge_state()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE me uuid:=rewards.cm154_require_member(); today date:=rewards.ac_day(); v rewards.admin_challenge_matches%ROWTYPE; admin boolean; slots jsonb;
BEGIN
 SELECT EXISTS(SELECT 1 FROM rewards.admin_challenge_admins WHERE player_id=me AND enabled) INTO admin;
 SELECT * INTO v FROM rewards.admin_challenge_matches WHERE member_id=me AND day=today AND state<>'rerolled';
 SELECT coalesce(jsonb_agg(slot ORDER BY slot),'[]'::jsonb) INTO slots FROM rewards.ac_candidates(me,CASE WHEN v.attempt=1 THEN v.admin_id ELSE NULL END);
 RETURN jsonb_build_object('enabled',(public.rewards_challenge_public()->>'enabled')::boolean,'day',today,'is_admin',admin,'slots',slots,'available',(SELECT available FROM rewards.wallets WHERE player_id=me),'today_match',CASE WHEN v.id IS NOT NULL THEN rewards.ac_match_json(v) ELSE NULL END,
  'member_matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at DESC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE member_id=me AND state<>'rerolled' ORDER BY day DESC,created_at DESC LIMIT 50) q),'[]'::jsonb),
  'admin_matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at ASC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE admin_id=me AND state<>'rerolled' ORDER BY day DESC,created_at ASC LIMIT 100) q),'[]'::jsonb),
  'streaks',coalesce((SELECT jsonb_agg(jsonb_build_object('role',role,'length',CASE WHEN last_day<today-1 THEN 0 ELSE length END,'best',best,'last_day',last_day)) FROM rewards.admin_challenge_streaks WHERE player_id=me),'[]'::jsonb),
  'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('kind',kind,'role',role,'earned_day',earned_day,'pip',pip,'delivered',delivered_at IS NOT NULL) ORDER BY earned_day DESC) FROM (SELECT * FROM rewards.admin_challenge_prizes WHERE player_id=me ORDER BY earned_day DESC LIMIT 100) z),'[]'::jsonb));
END $function$
;
CREATE OR REPLACE FUNCTION public.rewards_challenge_owner_monthly(p_day date, p_plato text, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid:=rewards.cm154_require_owner(); start_day date; end_day date; p uuid; max_wins bigint; v_wins bigint; amt int; result uuid; BEGIN
 IF p_reason IS NULL OR length(btrim(p_reason)) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'reason_required'; END IF;
 PERFORM rewards.ac_lock(); PERFORM rewards.ac_expire();
 SELECT first_day,last_day INTO start_day,end_day FROM rewards.ac_month(p_day); IF end_day IS NULL OR end_day>=rewards.ac_day() THEN RAISE EXCEPTION 'month_not_finished'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.admin_challenge_matches WHERE day BETWEEN start_day AND end_day AND state IN ('submitted','disputed')) THEN RAISE EXCEPTION 'unresolved_results'; END IF;
 SELECT member_id INTO p FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato)); IF p IS NULL THEN RAISE EXCEPTION 'member_not_found'; END IF;
 SELECT max(wins),max(wins) FILTER(WHERE admin_id=p) INTO max_wins,v_wins FROM (SELECT admin_id,count(*) wins FROM rewards.admin_challenge_matches WHERE day BETWEEN start_day AND end_day AND state='settled' AND winner='admin' GROUP BY admin_id) z;
 IF v_wins IS NULL OR v_wins<>max_wins OR v_wins=0 THEN RAISE EXCEPTION 'not_monthly_winner'; END IF;
 SELECT monthly_prize_pip INTO amt FROM rewards.admin_challenge_settings WHERE id; IF amt<=0 THEN RAISE EXCEPTION 'prize_not_configured'; END IF;
 INSERT INTO rewards.admin_challenge_prizes(player_id,role,kind,cycle_start,earned_day,pip) VALUES(p,'admin','monthly',start_day,end_day,amt) RETURNING id INTO result;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'admin_challenge.monthly_award','admin_challenge_prize',result,btrim(p_reason)); RETURN result;
END $function$
;
DROP FUNCTION rewards.ac_replay_late_winner(uuid,text);
DROP FUNCTION rewards.ac_owner_late_recoverable(rewards.admin_challenge_matches);
DROP FUNCTION rewards.ac_result_open(rewards.admin_challenge_matches);
DROP FUNCTION rewards.ac_result_deadline(rewards.admin_challenge_matches);
DROP FUNCTION rewards.ac_started_on_day(rewards.admin_challenge_matches);
DROP FUNCTION rewards.ac_result_now();
COMMIT;
