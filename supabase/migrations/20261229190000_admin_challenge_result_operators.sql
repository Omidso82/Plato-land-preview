-- R122: independent wheel result-entry delegation; no changes to existing scores/settings.
CREATE TABLE rewards.admin_challenge_result_operators (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 account_id uuid NOT NULL,
 plato_id text NOT NULL,
 display_name text NOT NULL,
 granted_by uuid NOT NULL,
 granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 revoked_at timestamptz,
 revoked_by uuid,
 CHECK ((revoked_at IS NULL) = (revoked_by IS NULL))
);
CREATE UNIQUE INDEX admin_challenge_result_operator_active ON rewards.admin_challenge_result_operators(account_id) WHERE revoked_at IS NULL;
ALTER TABLE rewards.admin_challenge_result_operators ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.admin_challenge_result_operators FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.rewards_challenge_results_access() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
 SELECT EXISTS(SELECT 1 FROM rewards.admin_challenge_result_operators g JOIN rewards.cm154_members() m ON m.account_id=g.account_id WHERE g.account_id=rewards.current_actor() AND g.revoked_at IS NULL)
 AND (SELECT count(*) FROM rewards.cm154_members() WHERE account_id=rewards.current_actor())=1
$$;

CREATE FUNCTION rewards.ac_require_result_operator() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE me uuid:=rewards.cm154_require_member();
BEGIN
 PERFORM 1 FROM rewards.admin_challenge_result_operators WHERE account_id=rewards.current_actor() AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'results_access_denied' USING ERRCODE='42501'; END IF;
 RETURN me;
END $$;

CREATE FUNCTION public.rewards_challenge_owner_result_operators() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner();
BEGIN
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'plato_id',g.plato_id,'name',g.display_name,'active',EXISTS(SELECT 1 FROM rewards.cm154_members() m WHERE m.account_id=g.account_id)) ORDER BY g.granted_at) FROM rewards.admin_challenge_result_operators g WHERE g.revoked_at IS NULL),'[]'::jsonb);
END $$;

CREATE FUNCTION public.rewards_challenge_owner_result_grant(p_plato text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); target record; gid uuid;
BEGIN
 IF p_plato IS NULL OR length(btrim(p_plato)) NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'invalid_action'; END IF;
 SELECT * INTO target FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato));
 IF NOT FOUND OR (SELECT count(*) FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato)))<>1 THEN RAISE EXCEPTION 'member_not_found'; END IF;
 IF target.account_id=actor THEN RAISE EXCEPTION 'results_owner_already_has_access'; END IF;
 INSERT INTO rewards.admin_challenge_result_operators(account_id,plato_id,display_name,granted_by) VALUES(target.account_id,target.plato_id,target.display_name,actor)
 ON CONFLICT(account_id) WHERE revoked_at IS NULL DO NOTHING RETURNING id INTO gid;
 IF gid IS NULL THEN RETURN false; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(actor,'admin_challenge.results_grant','admin_challenge_result_operator',gid,'Owner granted result submission',jsonb_build_object('target',target.account_id));
 RETURN true;
END $$;

CREATE FUNCTION public.rewards_challenge_owner_result_revoke(p_grant uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); target uuid;
BEGIN
 UPDATE rewards.admin_challenge_result_operators SET revoked_at=clock_timestamp(),revoked_by=actor WHERE id=p_grant AND revoked_at IS NULL RETURNING account_id INTO target;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details) VALUES(actor,'admin_challenge.results_revoke','admin_challenge_result_operator',p_grant,'Owner revoked result submission',jsonb_build_object('target',target));
 RETURN true;
END $$;

CREATE FUNCTION public.rewards_challenge_results_state(p_day date DEFAULT NULL,p_offset integer DEFAULT 0,p_filter text DEFAULT 'all') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE me uuid:=rewards.ac_require_result_operator(); today date:=rewards.ac_day(); d date:=coalesce(p_day,today);
BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 OR p_filter IS NULL OR p_filter NOT IN ('all','awaiting','submitted','settled','other') OR d>today THEN RAISE EXCEPTION 'invalid_action'; END IF;
 RETURN jsonb_build_object('day',today,'selected_day',d,'matches',coalesce((
 SELECT jsonb_agg((rewards.ac_match_json(q.m)-'note'-'decision_reason')||jsonb_build_object('can_submit',q.member_id<>me AND q.day=today AND q.state IN ('reserved','started')) ORDER BY q.created_at,q.id)
 FROM (SELECT x AS m,x.member_id,x.day,x.state,x.created_at,x.id FROM rewards.admin_challenge_matches x WHERE x.day=d AND (
 p_filter='all' OR (p_filter='awaiting' AND x.day=today AND x.state IN ('reserved','started')) OR (p_filter='submitted' AND x.state IN ('submitted','disputed')) OR (p_filter='settled' AND x.state='settled') OR (p_filter='other' AND (x.state IN ('void','expired','rerolled') OR (x.day<today AND x.state IN ('reserved','started'))))) ORDER BY x.created_at,x.id LIMIT 51 OFFSET p_offset) q),'[]'::jsonb));
END $$;

CREATE FUNCTION public.rewards_challenge_results_submit(p_match uuid,p_winner text,p_score text) RETURNS text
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

REVOKE ALL ON FUNCTION rewards.ac_require_result_operator() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rewards_challenge_results_access(),public.rewards_challenge_owner_result_operators(),public.rewards_challenge_owner_result_grant(text),public.rewards_challenge_owner_result_revoke(uuid),public.rewards_challenge_results_state(date,integer,text),public.rewards_challenge_results_submit(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.rewards_challenge_results_access(),public.rewards_challenge_owner_result_operators(),public.rewards_challenge_owner_result_grant(text),public.rewards_challenge_owner_result_revoke(uuid),public.rewards_challenge_results_state(date,integer,text),public.rewards_challenge_results_submit(uuid,text,text) TO authenticated;
