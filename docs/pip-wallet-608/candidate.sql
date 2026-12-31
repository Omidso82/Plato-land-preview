-- Candidate only: Issue 608, 2026-12-31. Apply only after isolated acceptance and release gates.
BEGIN;
ALTER TABLE rewards.admin_challenge_prizes ADD COLUMN pip_credited_at timestamptz, ADD COLUMN pip_credited_by uuid;
ALTER TABLE rewards.admin_challenge_prizes ADD CONSTRAINT pip_credit_not_delivered CHECK (pip_credited_at IS NULL OR delivered_at IS NULL), ADD CONSTRAINT pip_credit_actor_pair CHECK ((pip_credited_at IS NULL) = (pip_credited_by IS NULL));
CREATE TABLE rewards.pip_redemptions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 player_id uuid NOT NULL REFERENCES rewards.players(id),
 request_key uuid NOT NULL, pip integer NOT NULL CHECK (pip>0),
 status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','delivered','rejected')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 decided_at timestamptz, decided_by uuid, decision_note text,
 UNIQUE(player_id,request_key),
 CHECK ((status='pending' AND decided_at IS NULL AND decided_by IS NULL AND decision_note IS NULL) OR (status IN ('delivered','rejected') AND decided_at IS NOT NULL AND decided_by IS NOT NULL AND length(btrim(decision_note)) BETWEEN 1 AND 500))
);
CREATE INDEX pip_redemptions_player_status ON rewards.pip_redemptions(player_id,status);
ALTER TABLE rewards.pip_redemptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.pip_redemptions FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION rewards.pip_balance(p_player uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('earned',e,'reserved',r,'spent',s,'available',e-r-s)
 FROM (SELECT coalesce(sum(pip),0) e FROM rewards.admin_challenge_prizes WHERE player_id=p_player AND pip_credited_at IS NOT NULL) a,
 (SELECT coalesce(sum(pip) FILTER (WHERE status='pending'),0) r,coalesce(sum(pip) FILTER (WHERE status='delivered'),0) s FROM rewards.pip_redemptions WHERE player_id=p_player) b
$$;
REVOKE ALL ON FUNCTION rewards.pip_balance(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.rewards_pip_owner_credit(p_prize uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); v rewards.admin_challenge_prizes%ROWTYPE;
BEGIN
 SELECT * INTO v FROM rewards.admin_challenge_prizes WHERE id=p_prize;
 IF NOT FOUND THEN RAISE EXCEPTION 'prize_not_found'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=v.player_id FOR UPDATE;
 UPDATE rewards.admin_challenge_prizes SET pip_credited_at=clock_timestamp(),pip_credited_by=actor
 WHERE id=p_prize AND delivered_at IS NULL AND pip_credited_at IS NULL AND pip>0;
 IF NOT FOUND THEN RAISE EXCEPTION 'already_settled'; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason)
 VALUES(actor,'admin_challenge.pip_wallet_credit','admin_challenge_prize',p_prize,'Owner credit to pip wallet; no physical delivery');
END $$;
CREATE FUNCTION public.rewards_pip_my_state() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE me uuid:=rewards.cm154_require_member();
BEGIN
 RETURN rewards.pip_balance(me)||jsonb_build_object('credits',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'pip',pip,'earned_day',earned_day,'credited_at',pip_credited_at) ORDER BY pip_credited_at DESC) FROM rewards.admin_challenge_prizes WHERE player_id=me AND pip_credited_at IS NOT NULL),'[]'::jsonb),'requests',coalesce((SELECT jsonb_agg(to_jsonb(q)-'player_id'-'request_key'-'decided_by' ORDER BY created_at DESC) FROM rewards.pip_redemptions q WHERE player_id=me),'[]'::jsonb));
END $$;
CREATE FUNCTION public.rewards_pip_request(p_pip integer,p_key uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE me uuid:=rewards.cm154_require_member(); actor uuid:=rewards.current_actor(); existing rewards.pip_redemptions%ROWTYPE; rid uuid;
BEGIN
 IF p_pip IS NULL OR p_pip<=0 OR p_key IS NULL THEN RAISE EXCEPTION 'invalid_request'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=me FOR UPDATE;
 SELECT * INTO existing FROM rewards.pip_redemptions WHERE player_id=me AND request_key=p_key;
 IF FOUND THEN IF existing.pip<>p_pip THEN RAISE EXCEPTION 'request_key_conflict'; END IF; RETURN existing.id; END IF;
 IF (rewards.pip_balance(me)->>'available')::bigint<p_pip THEN RAISE EXCEPTION 'insufficient_pip'; END IF;
 INSERT INTO rewards.pip_redemptions(player_id,pip,request_key) VALUES(me,p_pip,p_key) RETURNING id INTO rid;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'pip.request','pip_redemption',rid,'Member requested physical item redemption');
 RETURN rid;
END $$;
CREATE FUNCTION public.rewards_pip_owner_state() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=rewards.cm154_require_owner();
BEGIN
 RETURN jsonb_build_object('pending_count',(SELECT count(*) FROM rewards.pip_redemptions WHERE status='pending'),'requests',coalesce((SELECT jsonb_agg((to_jsonb(q)-'request_key'-'decided_by')||jsonb_build_object('name',m.display_name,'plato_id',m.plato_id) ORDER BY q.created_at DESC) FROM rewards.pip_redemptions q LEFT JOIN rewards.cm154_members() m ON m.member_id=q.player_id),'[]'::jsonb));
END $$;
CREATE FUNCTION public.rewards_pip_owner_decide(p_request uuid,p_target text,p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); me uuid;
BEGIN
 IF p_target IS NULL OR p_target NOT IN ('delivered','rejected') OR p_note IS NULL OR length(btrim(p_note)) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'invalid_decision'; END IF;
 SELECT player_id INTO me FROM rewards.pip_redemptions WHERE id=p_request;
 IF NOT FOUND THEN RAISE EXCEPTION 'request_not_found'; END IF;
 PERFORM 1 FROM rewards.players WHERE id=me FOR UPDATE;
 UPDATE rewards.pip_redemptions SET status=p_target,decided_at=clock_timestamp(),decided_by=actor,decision_note=btrim(p_note) WHERE id=p_request AND status='pending';
 IF NOT FOUND THEN RAISE EXCEPTION 'already_decided'; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'pip.'||p_target,'pip_redemption',p_request,btrim(p_note));
END $$;
-- Old clients must not label a credit as physical delivery, or circumvent the redemption workflow.
CREATE OR REPLACE FUNCTION public.rewards_challenge_owner_delivered(p_prize uuid,p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN PERFORM rewards.cm154_require_owner(); RAISE EXCEPTION 'wallet_credit_required'; END $$;
CREATE OR REPLACE FUNCTION public.rewards_challenge_owner_state(p_day date DEFAULT NULL::date, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid:=rewards.cm154_require_owner(); start_day date; end_day date; today date:=rewards.ac_day(); BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'invalid_offset'; END IF;
 SELECT first_day,last_day INTO start_day,end_day FROM rewards.ac_month(coalesce(p_day,today)); IF start_day IS NULL THEN RAISE EXCEPTION 'invalid_month'; END IF;
 RETURN jsonb_build_object('settings',(SELECT to_jsonb(s)-'id' FROM rewards.admin_challenge_settings s WHERE id),'day',today,'month_start',start_day,'month_end',end_day,
 'admins',coalesce((SELECT jsonb_agg(jsonb_build_object('plato_id',m.plato_id,'name',m.display_name,'slot',a.slot,'capacity',a.capacity,'enabled',a.enabled,'games',a.games,'used',(SELECT count(*) FROM rewards.admin_challenge_matches x WHERE x.admin_id=a.player_id AND x.day=today AND x.state NOT IN ('rerolled','void','expired'))) ORDER BY a.slot) FROM rewards.admin_challenge_admins a JOIN rewards.cm154_members() m ON m.member_id=a.player_id),'[]'::jsonb),
 'matches',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day DESC,q.created_at DESC) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE day BETWEEN start_day AND end_day ORDER BY day DESC,created_at DESC LIMIT 51 OFFSET p_offset) q),'[]'::jsonb),
 'unresolved',coalesce((SELECT jsonb_agg(rewards.ac_match_json(q.m) ORDER BY q.day,q.created_at) FROM (SELECT x AS m,x.day,x.created_at FROM rewards.admin_challenge_matches x WHERE state IN ('submitted','disputed') ORDER BY day,created_at LIMIT 100) q),'[]'::jsonb),
 'admin_rank',rewards.ac_rank(start_day,end_day,'admin'),'member_rank',rewards.ac_rank(start_day,end_day,'member'),
 'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',q.id,'name',m.display_name,'plato_id',m.plato_id,'kind',q.kind,'role',q.role,'pip',q.pip,'earned_day',q.earned_day,'delivered',q.delivered_at IS NOT NULL,'credited',q.pip_credited_at IS NOT NULL) ORDER BY q.earned_day DESC) FROM (SELECT * FROM rewards.admin_challenge_prizes WHERE (delivered_at IS NULL AND pip_credited_at IS NULL) OR earned_day BETWEEN start_day AND end_day ORDER BY earned_day DESC LIMIT 300) q LEFT JOIN rewards.cm154_members() m ON m.member_id=q.player_id),'[]'::jsonb));
END $function$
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
  'streaks',coalesce((SELECT jsonb_agg(jsonb_build_object('role',role,'length',CASE WHEN last_day<today-1 AND NOT (last_day=today-2 AND EXISTS(SELECT 1 FROM rewards.admin_challenge_matches x WHERE x.day=today-1 AND rewards.ac_result_open(x) AND ((role='member' AND x.member_id=me) OR (role='admin' AND x.admin_id=me)))) THEN 0 ELSE length END,'best',best,'last_day',last_day)) FROM rewards.admin_challenge_streaks WHERE player_id=me),'[]'::jsonb),
  'prizes',coalesce((SELECT jsonb_agg(jsonb_build_object('kind',kind,'role',role,'earned_day',earned_day,'pip',pip,'delivered',delivered_at IS NOT NULL,'credited',pip_credited_at IS NOT NULL) ORDER BY earned_day DESC) FROM (SELECT * FROM rewards.admin_challenge_prizes WHERE player_id=me ORDER BY earned_day DESC LIMIT 100) z),'[]'::jsonb));
END $function$
;
REVOKE ALL ON FUNCTION public.rewards_pip_owner_credit(uuid),public.rewards_pip_my_state(),public.rewards_pip_request(integer,uuid),public.rewards_pip_owner_state(),public.rewards_pip_owner_decide(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_pip_owner_credit(uuid),public.rewards_pip_my_state(),public.rewards_pip_request(integer,uuid),public.rewards_pip_owner_state(),public.rewards_pip_owner_decide(uuid,text,text) TO authenticated;
COMMIT;
