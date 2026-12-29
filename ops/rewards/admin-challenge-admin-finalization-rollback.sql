-- Roll back only RPC definitions; never reverse settled results or awarded points.
BEGIN;
CREATE OR REPLACE FUNCTION public.rewards_challenge_action(p_match uuid,p_action text,p_winner text DEFAULT NULL,p_score text DEFAULT NULL,p_note text DEFAULT NULL) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE r rewards.admin_challenge_matches%ROWTYPE; me uuid; owner_actor uuid; owner_action boolean:=p_action IN ('resolve','void');
BEGIN
 IF p_match IS NULL OR p_action IS NULL OR length(coalesce(p_score,''))>100 OR length(coalesce(p_note,''))>500 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 IF owner_action THEN owner_actor:=rewards.cm154_require_owner(); ELSE me:=rewards.cm154_require_member(); END IF;
 PERFORM rewards.ac_lock(); SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF NOT owner_action AND me NOT IN (r.member_id,r.admin_id) THEN RAISE EXCEPTION 'denied' USING ERRCODE='42501'; END IF;
 IF p_action='start' AND r.state='reserved' AND r.day=rewards.ac_day() THEN
  UPDATE rewards.admin_challenge_matches SET state='started',started_at=clock_timestamp() WHERE id=r.id;
 ELSIF p_action='submit' AND me=r.admin_id AND r.state IN ('reserved','started') AND r.day=rewards.ac_day() AND p_winner IN ('admin','member') AND length(btrim(coalesce(p_score,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='submitted',winner=p_winner,score=btrim(p_score),submitted_at=clock_timestamp() WHERE id=r.id;
 ELSIF p_action='confirm' AND me=r.member_id AND r.state='submitted' THEN PERFORM rewards.ac_settle(r.id,r.winner,NULL);
 ELSIF p_action='dispute' AND me=r.member_id AND r.state='submitted' AND length(btrim(coalesce(p_note,'')))>0 THEN
  UPDATE rewards.admin_challenge_matches SET state='disputed',note=btrim(p_note) WHERE id=r.id;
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
 SELECT jsonb_agg((rewards.ac_match_json(q.m)-'note'-'decision_reason')||jsonb_build_object('can_submit',q.member_id<>me AND q.day=today AND q.state IN ('reserved','started')) ORDER BY q.created_at,q.id)
 FROM (SELECT x AS m,x.member_id,x.day,x.state,x.created_at,x.id FROM rewards.admin_challenge_matches x WHERE x.day=d AND (
 p_filter='all' OR (p_filter='awaiting' AND x.day=today AND x.state IN ('reserved','started')) OR (p_filter='submitted' AND x.state IN ('submitted','disputed')) OR (p_filter='settled' AND x.state='settled') OR (p_filter='other' AND (x.state IN ('void','expired','rerolled') OR (x.day<today AND x.state IN ('reserved','started'))))) ORDER BY x.created_at,x.id LIMIT 51 OFFSET p_offset) q),'[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.rewards_challenge_results_submit(p_match uuid,p_winner text,p_score text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE me uuid:=rewards.ac_require_result_operator(); r rewards.admin_challenge_matches%ROWTYPE;
BEGIN
 IF p_match IS NULL OR p_winner IS NULL OR p_winner NOT IN ('member','admin') OR length(btrim(coalesce(p_score,''))) NOT BETWEEN 1 AND 100 OR length(coalesce(p_score,''))>100 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 PERFORM rewards.ac_lock();
 SELECT * INTO STRICT r FROM rewards.admin_challenge_matches WHERE id=p_match FOR UPDATE;
 IF r.member_id=me THEN RAISE EXCEPTION 'results_own_member_denied' USING ERRCODE='42501'; END IF;
 IF r.state NOT IN ('reserved','started') OR r.day<>rewards.ac_day() THEN RAISE EXCEPTION 'invalid_state'; END IF;
 UPDATE rewards.admin_challenge_matches SET state='submitted',winner=p_winner,score=btrim(p_score),submitted_at=clock_timestamp() WHERE id=r.id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(rewards.current_actor(),'admin_challenge.delegate_submit','admin_challenge_match',r.id,'Delegated result awaiting member confirmation',jsonb_build_object('winner',p_winner,'score',btrim(p_score)));
 RETURN 'submitted';
END $$;
COMMIT;
