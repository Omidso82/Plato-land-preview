-- CM154 candidate: owner approval, immutable referrals, scoped authenticated directory.
-- Release only after synthetic DB/UI + authorization + avatar tests (IR only).
CREATE TABLE rewards.referrals_cm154 (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 referrer_id uuid NOT NULL REFERENCES rewards.players(id),
 invited_normalized_id text NOT NULL CHECK (invited_normalized_id ~ '^[a-z0-9_-]{1,80}$'),
 invited_id uuid REFERENCES rewards.players(id),
 requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 decision_at timestamptz,
 decided_by uuid,
 state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approved','rejected','credited')),
 decision_reason text,
 qualified_from date, qualified_to date,
 award_event_id uuid REFERENCES rewards.activity_events(id),
 award_transaction_id uuid REFERENCES rewards.point_transactions(id),
 CHECK (invited_id IS NULL OR invited_id<>referrer_id),
 CHECK ((state='credited')=(award_transaction_id IS NOT NULL)),
 CHECK (state NOT IN ('approved','credited') OR (invited_id IS NOT NULL AND decision_at IS NOT NULL)),
 CHECK (state<>'credited' OR qualified_to-qualified_from=6)
);
CREATE UNIQUE INDEX cm154_one_pending_pair ON rewards.referrals_cm154(referrer_id,invited_normalized_id) WHERE state='pending';
CREATE UNIQUE INDEX cm154_one_approved_id ON rewards.referrals_cm154(invited_normalized_id) WHERE state IN ('approved','credited');
CREATE UNIQUE INDEX cm154_one_approved_player ON rewards.referrals_cm154(invited_id) WHERE state IN ('approved','credited');
ALTER TABLE rewards.referrals_cm154 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.referrals_cm154 FROM PUBLIC,anon,authenticated,service_role;

-- No emails, owner notes, reward purchase data or raw ledger entries in public responses.
CREATE FUNCTION rewards.cm154_members()
RETURNS TABLE(member_id uuid, account_id uuid, display_name text, plato_id text, normalized_id text, total bigint, avatar_key text)
LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 SELECT m.id,p.id,p.display_name,p.plato_id,lower(btrim(p.plato_id)),w.lifetime_earned,p.avatar_url
 FROM rewards.players m JOIN public.profiles p ON p.id=m.auth_user_id
 JOIN rewards.wallets w ON w.player_id=m.id
 JOIN rewards.auth_account_projection a ON a.id=p.id AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=now())
 WHERE m.status='active' AND nullif(btrim(p.plato_id),'') IS NOT NULL
 AND EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=m.id AND l.auth_user_id=p.id
 AND l.normalized_id=lower(btrim(p.plato_id)) AND l.valid_from<=now() AND l.verified_at<=now() AND (l.valid_until IS NULL OR l.valid_until>now()))
$$;
REVOKE ALL ON FUNCTION rewards.cm154_members() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION rewards.cm154_require_member() RETURNS uuid LANGUAGE plpgsql STABLE SET search_path='pg_catalog' AS $$
DECLARE v uuid; n integer;
BEGIN
 SELECT count(*),min(member_id::text)::uuid INTO n,v FROM rewards.cm154_members() WHERE account_id=rewards.current_actor();
 IF n<>1 THEN RAISE EXCEPTION 'Verified active member required' USING ERRCODE='42501'; END IF;
 RETURN v;
END $$;
REVOKE ALL ON FUNCTION rewards.cm154_require_member() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION rewards.cm154_require_owner() RETURNS uuid LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.current_actor();
BEGIN
 PERFORM rewards.require_manager_permission(actor,'rules.manage');
 IF public.current_user_role() IS DISTINCT FROM 'owner' THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
 RETURN actor;
END $$;
REVOKE ALL ON FUNCTION rewards.cm154_require_owner() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards.cm154_require_viewer() RETURNS void LANGUAGE plpgsql STABLE SET search_path='pg_catalog' AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection a WHERE a.id=rewards.current_actor()
  AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=now()))
 THEN RAISE EXCEPTION 'Confirmed account required' USING ERRCODE='42501'; END IF;
END $$;
REVOKE ALL ON FUNCTION rewards.cm154_require_viewer() FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION rewards.cm154_safe_podium(p_draw jsonb,p_complete boolean)
RETURNS TABLE(rank_no integer,registration_id uuid) LANGUAGE plpgsql STABLE SET search_path='pg_catalog' AS $$
BEGIN
 IF p_complete IS DISTINCT FROM true THEN RETURN; END IF;
 RETURN QUERY SELECT p.rank_no,p.registration_id FROM private.cm130_official_podium(p_draw) p;
 -- Invalid historic draws are omitted, never guessed.
 EXCEPTION WHEN no_data_found OR too_many_rows OR invalid_text_representation OR raise_exception THEN RETURN;
END $$;
REVOKE ALL ON FUNCTION rewards.cm154_safe_podium(jsonb,boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.rewards_club_directory(p_search text DEFAULT '',p_offset integer DEFAULT 0)
RETURNS TABLE(display_name text,plato_id text,points bigint,has_photo boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
BEGIN
 PERFORM rewards.cm154_require_viewer();
 IF p_search IS NULL OR length(p_search)>80 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid search'; END IF;
 RETURN QUERY SELECT m.display_name,m.plato_id,m.total,m.avatar_key IS NOT NULL FROM rewards.cm154_members() m
 WHERE strpos(lower(m.display_name),lower(btrim(p_search)))>0 OR strpos(m.normalized_id,lower(btrim(p_search)))>0 OR btrim(p_search)=''
 ORDER BY lower(m.display_name),m.normalized_id LIMIT 21 OFFSET p_offset;
END $$;

CREATE FUNCTION public.rewards_club_member_profile(p_plato_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE m record; categories jsonb; honors jsonb;
BEGIN
 PERFORM rewards.cm154_require_viewer();
 SELECT * INTO STRICT m FROM rewards.cm154_members() x WHERE x.normalized_id=lower(btrim(p_plato_id));
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'points',points) ORDER BY k),'[]'::jsonb) INTO categories FROM (
 SELECT CASE WHEN e.event_type='daily_activity' THEN 'daily_activity'
 WHEN e.event_type IN ('profile_completion','profile_photo') THEN 'profile'
 WHEN e.event_type='tournament_registration' THEN 'tournament_registration'
 WHEN e.event_type IN ('tournament_first_place','tournament_second_place','tournament_third_place') THEN 'honors'
 WHEN e.event_type='challenge_award' THEN 'challenge'
 WHEN e.event_type='referral_award' THEN 'referral'
 WHEN e.event_type IN ('tournament_no_show','tournament_withdrawal','manual_debit','correction') THEN 'adjustment'
 ELSE 'other_credit' END k,sum(tx.delta_earned)::bigint points
 FROM rewards.point_transactions tx LEFT JOIN rewards.activity_events e ON e.id=tx.event_id AND e.player_id=tx.player_id
 WHERE tx.player_id=m.member_id AND tx.delta_earned<>0 GROUP BY 1) a;
 -- Current official engine podiums (even when no club points awarded) + prior canonical results.
 -- No drafts/unofficial finishes, no manual-award title or client data.
 WITH podium AS (
  SELECT t.id::text AS id,t.title,t.game_type,t.completed_at,p.rank_no AS placement
  FROM public.tournaments t JOIN public.tournament_knockout_draws d ON d.tournament_id=t.id
  JOIN private.p02_registration_config c ON c.tournament_id=t.id
  CROSS JOIN LATERAL rewards.cm154_safe_podium(d.draw,
   ( t.status='completed' AND t.completed_at IS NOT NULL AND d.locked_at IS NOT NULL AND c.roster_locked_at IS NOT NULL
    AND private.cm128_complete_draw(d.draw,d.revision,c.rules,EXISTS(SELECT 1 FROM private.p03_group_stage g WHERE g.tournament_id=t.id AND g.finalized))
    )) p
  JOIN public.registrations r ON r.id=p.registration_id AND r.tournament_id=t.id
  WHERE t.status='completed' AND t.completed_at IS NOT NULL AND private.is_tournament_public(t.id) AND r.player_id=m.account_id
   AND r.status='approved' AND NOT r.is_reserve
 ), legacy AS (
  SELECT t.id::text AS id,t.title,t.game_type,t.completed_at,r.placement
  FROM public.tournaments t JOIN public.tournament_results r ON r.tournament_id=t.id
  WHERE t.status='completed' AND t.completed_at IS NOT NULL AND private.is_tournament_public(t.id)
   AND r.player_id=m.account_id AND r.placement BETWEEN 1 AND 3
   AND NOT EXISTS(SELECT 1 FROM public.tournament_knockout_draws d WHERE d.tournament_id=t.id)
 ), series2_matches AS (
   -- The historical Series 2 status is still groups_drawn; use the complete
   -- recorded knockout and exact latest history instead of that stale label.
   SELECT b.stage,sm.match,p.updated_at,
      CASE WHEN sm.match->>'score1' ~ '^[0-9]{1,3}$' AND sm.match->>'score2' ~ '^[0-9]{1,3}$'
           THEN CASE WHEN (sm.match->>'score1')::int>(sm.match->>'score2')::int THEN sm.match->>'player1'
                     WHEN (sm.match->>'score2')::int>(sm.match->>'score1')::int THEN sm.match->>'player2' END END AS computed_winner
   FROM public.plato_land_series2_tournament_progression p
   CROSS JOIN LATERAL jsonb_each(CASE WHEN jsonb_typeof(p.progression->'brackets')='object' THEN p.progression->'brackets' ELSE '{}'::jsonb END) b(stage,matches)
   CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(b.matches)='array' THEN b.matches ELSE '[]'::jsonb END) sm(match)
   WHERE p.tournament_key='series2'
 ), series2_verified AS (
   SELECT * FROM series2_matches
   WHERE computed_winner IS NOT NULL AND computed_winner=match->>'winner'
     AND nullif(match->>'player1','') IS NOT NULL AND nullif(match->>'player2','') IS NOT NULL
     AND lower(match->>'player1')<>lower(match->>'player2')
     AND match->'result_history'->-1->>'winner'=match->>'winner'
     AND match->'result_history'->-1->>'score1'=match->>'score1'
     AND match->'result_history'->-1->>'score2'=match->>'score2'
     AND nullif(match->'result_history'->-1->>'recorded_at','') IS NOT NULL
 ), series2_results AS (
   SELECT stage,match,updated_at FROM series2_verified
   WHERE (SELECT count(*)=16 FROM series2_matches)
     AND (SELECT count(*)=16 AND count(DISTINCT match->>'id')=16
          AND count(*) FILTER(WHERE stage='round16')=8
          AND count(*) FILTER(WHERE stage='quarter')=4
          AND count(*) FILTER(WHERE stage='semi')=2
          AND count(*) FILTER(WHERE stage='final')=1
          AND count(*) FILTER(WHERE stage='third_place')=1 FROM series2_verified)
     AND stage IN ('final','third_place')
 ), series3_results AS (
   SELECT stage_key,player_a_plato_id AS a,player_b_plato_id AS b,score_a,score_b,updated_at
   FROM public.plato_land_series3_public_knockout_results
   WHERE stage_key IN ('final','thirdPlace') AND result_status='completed' AND score_a<>score_b
 ), series4_results AS (
   SELECT r.stage,r.plato_a AS a,r.plato_b AS b,r.points_a AS score_a,r.points_b AS score_b,h.saved_at
   FROM public.plato_land_temp_series4_knockout_results() r
   JOIN public.plato_land_series4_knockout_scores s ON s.match_id=r.match_key
   JOIN public.plato_land_series4_knockout_score_history h ON h.match_id=s.match_id AND h.version=s.version AND h.score_a=s.score_a AND h.score_b=s.score_b
   WHERE public.series4_public_features_status() AND r.stage IN ('final','third_place') AND r.points_a<>r.points_b
 ), old_podium AS (
   SELECT 'backgammon-series2' AS id,'سری دوم تخته‌نرد' AS title,'تخته‌نرد' AS game_type,
     (SELECT max(updated_at) FROM series2_results) AS completed_at,p.placement,p.plato_id
   FROM series2_results r CROSS JOIN LATERAL (VALUES
     (CASE WHEN r.stage='final' THEN 1 ELSE 3 END,r.match->>'winner'),
     (CASE WHEN r.stage='final' THEN 2 ELSE NULL END,CASE WHEN r.match->>'winner'=r.match->>'player1' THEN r.match->>'player2' ELSE r.match->>'player1' END)) p(placement,plato_id)
   WHERE p.placement IS NOT NULL
   UNION ALL
   SELECT 'backgammon-series3' AS id,'سری سوم تخته‌نرد' AS title,'تخته‌نرد' AS game_type,
     (SELECT max(updated_at) FROM series3_results) AS completed_at,p.placement,p.plato_id
   FROM series3_results r CROSS JOIN LATERAL (VALUES
      (CASE WHEN r.stage_key='final' THEN 1 ELSE 3 END,CASE WHEN r.score_a>r.score_b THEN r.a ELSE r.b END),
      (CASE WHEN r.stage_key='final' THEN 2 ELSE NULL END,CASE WHEN r.score_a>r.score_b THEN r.b ELSE r.a END)) p(placement,plato_id)
   WHERE p.placement IS NOT NULL AND (SELECT count(*)=2 AND count(*) FILTER(WHERE stage_key='final')=1 AND count(*) FILTER(WHERE stage_key='thirdPlace')=1 FROM series3_results)
   UNION ALL
   SELECT 'backgammon-series4','سری چهارم تخته‌نرد','تخته‌نرد',
     (SELECT max(saved_at) FROM series4_results),p.placement,p.plato_id
   FROM series4_results r CROSS JOIN LATERAL (VALUES
      (CASE WHEN r.stage='final' THEN 1 ELSE 3 END,CASE WHEN r.score_a>r.score_b THEN r.a ELSE r.b END),
      (CASE WHEN r.stage='final' THEN 2 ELSE NULL END,CASE WHEN r.score_a>r.score_b THEN r.b ELSE r.a END)) p(placement,plato_id)
   WHERE p.placement IS NOT NULL AND (SELECT count(*)=2 AND count(*) FILTER(WHERE stage='final')=1 AND count(*) FILTER(WHERE stage='third_place')=1 FROM series4_results)
 ), all_rows AS (SELECT * FROM podium UNION SELECT * FROM legacy
 UNION SELECT id,title,game_type,completed_at,placement FROM old_podium WHERE lower(btrim(plato_id))=m.normalized_id)
 SELECT coalesce(jsonb_agg(jsonb_build_object('title',title,'game',game_type,'date',completed_at,'placement',placement) ORDER BY completed_at DESC,placement),'[]'::jsonb) INTO honors FROM all_rows;
 RETURN jsonb_build_object('display_name',m.display_name,'plato_id',m.plato_id,'points',m.total,'has_photo',m.avatar_key IS NOT NULL,'categories',categories,'honors',honors);
END $$;
-- Authorization for an IR avatar derivative: only the *current* object of an eligible member.
-- Return only a non-reversible digest of the random canonical path, never the path or account UUID.
-- Existing own-avatar API remains unchanged. Caller must use the member-specific handler.
CREATE FUNCTION public.rewards_club_avatar_digest(p_plato_id text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE k text;
BEGIN
 PERFORM rewards.cm154_require_viewer();
 SELECT avatar_key INTO STRICT k FROM rewards.cm154_members() WHERE normalized_id=lower(btrim(p_plato_id)) AND (avatar_key IS NULL OR avatar_key LIKE 'plato-land/accounts/'||account_id||'/avatars/%');
 IF k IS NULL OR k !~ '^plato-land/accounts/[0-9a-f-]{36}/avatars/[0-9a-f-]{36}\.(jpg|png|webp)$' THEN RETURN NULL; END IF;
 RETURN encode(sha256(convert_to(k,'UTF8')),'hex');
END $$;
-- Qualification is based on actual daily awards, not wallet balance or manual credits.
CREATE FUNCTION rewards.cm154_referral_evidence(p_player uuid,p_requested timestamptz)
RETURNS TABLE(start_day date,end_day date,points bigint)
LANGUAGE sql STABLE SET search_path='pg_catalog' AS $$
 WITH days AS (
  SELECT e.activity_date AS activity_day,sum(t.delta_earned)::bigint AS points
  FROM rewards.activity_events e JOIN rewards.point_transactions t ON t.event_id=e.id AND t.player_id=e.player_id
  JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.scoring_rules r ON r.id=v.rule_id AND r.rule_key='daily_activity'
  WHERE e.player_id=p_player AND e.event_type='daily_activity' AND e.status='eligible'
    AND e.activity_date>=(p_requested AT TIME ZONE 'Asia/Tehran')::date AND e.activity_date<=(now() AT TIME ZONE 'Asia/Tehran')::date
    AND t.created_at>=p_requested AND NOT EXISTS(SELECT 1 FROM rewards.late_event_reviews lr WHERE lr.event_id=e.id AND lr.rejected_at IS NOT NULL)
  GROUP BY e.activity_date HAVING sum(t.delta_earned)>0
 ), windows AS (
  SELECT activity_day,lag(activity_day,6) OVER (ORDER BY activity_day) AS first_day,sum(days.points) OVER(ORDER BY activity_day ROWS BETWEEN 6 PRECEDING AND CURRENT ROW)::bigint AS total FROM days
 )
 SELECT first_day,activity_day,total FROM windows WHERE activity_day-first_day=6 AND total>=70 ORDER BY activity_day LIMIT 1
$$;
REVOKE ALL ON FUNCTION rewards.cm154_referral_evidence(uuid,timestamptz) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.rewards_submit_referral(p_plato_id text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE me uuid:=rewards.cm154_require_member(); v text:=lower(btrim(p_plato_id)); result uuid;
BEGIN
 IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club paused'; END IF;
 IF v IS NULL OR v !~ '^[a-z0-9_-]{1,80}$' OR EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=me AND normalized_id=v) THEN RAISE EXCEPTION 'Invalid referred Plato ID'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.referrals_cm154 WHERE invited_normalized_id=v AND state IN ('approved','credited')) THEN RAISE EXCEPTION 'Referral already attributed'; END IF;
 INSERT INTO rewards.referrals_cm154(referrer_id,invited_normalized_id) VALUES(me,v)
 ON CONFLICT(referrer_id,invited_normalized_id) WHERE state='pending' DO NOTHING RETURNING id INTO result;
 IF result IS NULL THEN SELECT id INTO STRICT result FROM rewards.referrals_cm154 WHERE referrer_id=me AND invited_normalized_id=v AND state='pending'; END IF;
 RETURN result;
END $$;
CREATE FUNCTION public.rewards_owner_referrals(p_offset integer DEFAULT 0)
RETURNS TABLE(referral_id uuid,referrer_name text,referrer_plato_id text,invited_plato_id text,invited_name text,requested_at timestamptz,state text,ready_to_approve boolean,qualified_from date,qualified_to date)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
BEGIN
 PERFORM rewards.cm154_require_owner();
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
 RETURN QUERY SELECT q.id,m.display_name,m.plato_id,q.invited_normalized_id,i.display_name,q.requested_at,q.state,
 i.member_id IS NOT NULL AND m.member_id IS NOT NULL AND i.member_id<>m.member_id,q.qualified_from,q.qualified_to
 FROM rewards.referrals_cm154 q LEFT JOIN rewards.cm154_members() m ON m.member_id=q.referrer_id
 LEFT JOIN rewards.cm154_members() i ON i.normalized_id=q.invited_normalized_id
 ORDER BY CASE q.state WHEN 'pending' THEN 0 WHEN 'approved' THEN 1 ELSE 2 END,q.requested_at DESC,q.id LIMIT 21 OFFSET p_offset;
END $$;
CREATE FUNCTION public.rewards_owner_decide_referral(p_referral uuid,p_approve boolean,p_reason text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); q rewards.referrals_cm154%ROWTYPE; target uuid;
BEGIN
 IF p_approve IS NULL OR length(coalesce(btrim(p_reason),'')) NOT BETWEEN 1 AND 300 THEN RAISE EXCEPTION 'Decision reason required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.cm154.referral.approval',0));
 SELECT * INTO STRICT q FROM rewards.referrals_cm154 WHERE id=p_referral FOR UPDATE;
 IF q.state<>'pending' THEN RAISE EXCEPTION 'Referral already decided'; END IF;
 IF p_approve THEN
  IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club paused'; END IF;
  SELECT member_id INTO STRICT target FROM rewards.cm154_members() WHERE normalized_id=q.invited_normalized_id;
  IF target=q.referrer_id OR NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=q.referrer_id) THEN RAISE EXCEPTION 'Ineligible identity'; END IF;
  -- Owner attests actual group invitation; no backdated activity before request.
  IF EXISTS(SELECT 1 FROM rewards.activity_events e JOIN rewards.point_transactions t ON t.event_id=e.id
   WHERE e.player_id=target AND e.event_type='daily_activity' AND t.delta_earned>0 AND (t.created_at<q.requested_at OR e.activity_date<(q.requested_at AT TIME ZONE 'Asia/Tehran')::date)) THEN RAISE EXCEPTION 'Invited member already active before request'; END IF;
  UPDATE rewards.referrals_cm154 SET state='approved',invited_id=target,decision_at=clock_timestamp(),decided_by=actor,decision_reason=btrim(p_reason) WHERE id=q.id;
 ELSE
  UPDATE rewards.referrals_cm154 SET state='rejected',decision_at=clock_timestamp(),decided_by=actor,decision_reason=btrim(p_reason) WHERE id=q.id;
 END IF;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,CASE WHEN p_approve THEN 'referral.approved' ELSE 'referral.rejected' END,'referral',q.id,btrim(p_reason));
 RETURN CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END;
END $$;

CREATE FUNCTION public.rewards_my_referrals(p_offset integer DEFAULT 0)
RETURNS TABLE(invited_plato_id text,state text,requested_at timestamptz,streak_days integer,qualified_from date,qualified_to date,award_points bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE me uuid:=rewards.cm154_require_member();
BEGIN
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
 RETURN QUERY SELECT q.invited_normalized_id,q.state,q.requested_at,
 CASE WHEN q.state='credited' THEN 7 WHEN q.state='approved' THEN coalesce((
  WITH days AS (SELECT DISTINCT e.activity_date AS activity_day FROM rewards.activity_events e JOIN rewards.point_transactions t ON t.event_id=e.id AND t.player_id=e.player_id
   JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.scoring_rules r ON r.id=v.rule_id AND r.rule_key='daily_activity'
   WHERE e.player_id=q.invited_id AND e.event_type='daily_activity' AND e.status='eligible' AND t.delta_earned>0 AND t.created_at>=q.requested_at
    AND e.activity_date>=(q.requested_at AT TIME ZONE 'Asia/Tehran')::date
    AND e.activity_date<=(now() AT TIME ZONE 'Asia/Tehran')::date
    AND NOT EXISTS(SELECT 1 FROM rewards.late_event_reviews lr WHERE lr.event_id=e.id AND lr.rejected_at IS NOT NULL)),
   islands AS (SELECT activity_day,activity_day-row_number() OVER(ORDER BY activity_day)::integer AS grp FROM days)
  SELECT least(7,count(*))::integer FROM islands GROUP BY grp HAVING max(activity_day)>=(now() AT TIME ZONE 'Asia/Tehran')::date-1 ORDER BY max(activity_day) DESC LIMIT 1),0) ELSE 0 END,
 q.qualified_from,q.qualified_to,CASE WHEN q.state='credited' THEN 80::bigint ELSE 0::bigint END
 FROM rewards.referrals_cm154 q WHERE q.referrer_id=me ORDER BY q.requested_at DESC,q.id LIMIT 21 OFFSET p_offset;
END $$;

INSERT INTO rewards.scoring_rules(rule_key,enabled) VALUES('referral_award',true);
INSERT INTO rewards.scoring_rule_versions(rule_id,version,points,frequency,conditions,effective_from)
 SELECT id,1,80,'event','{}'::jsonb,clock_timestamp() FROM rewards.scoring_rules WHERE rule_key='referral_award';

CREATE FUNCTION private.cm154_award_referrals() RETURNS integer
LANGUAGE plpgsql SET search_path='pg_catalog' AS $$
DECLARE q record; evidence record; v uuid; e uuid; tx uuid; n integer:=0;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Maintenance role required' USING ERRCODE='42501'; END IF;
 IF NOT pg_try_advisory_xact_lock(hashtextextended('rewards.cm154.referral.award',0)) THEN RETURN 0; END IF;
 IF NOT rewards.report_mode_is_active() THEN RETURN 0; END IF;
 SELECT rv.id INTO STRICT v FROM rewards.scoring_rule_versions rv JOIN rewards.scoring_rules r ON r.id=rv.rule_id
 WHERE r.rule_key='referral_award' AND r.enabled AND rv.points=80 AND rv.effective_from<=clock_timestamp() AND (rv.effective_until IS NULL OR rv.effective_until>clock_timestamp());
 FOR q IN SELECT r.* FROM rewards.referrals_cm154 r JOIN rewards.cm154_members() a ON a.member_id=r.referrer_id
  JOIN rewards.cm154_members() b ON b.member_id=r.invited_id AND b.normalized_id=r.invited_normalized_id
  WHERE r.state='approved' AND EXISTS(SELECT 1 FROM rewards.cm154_referral_evidence(r.invited_id,r.requested_at)) ORDER BY r.requested_at,r.id LIMIT 100 FOR UPDATE OF r SKIP LOCKED LOOP
  BEGIN
   SELECT * INTO evidence FROM rewards.cm154_referral_evidence(q.invited_id,q.requested_at);
   IF NOT FOUND THEN CONTINUE; END IF;
   INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
    VALUES(q.referrer_id,'referral_award',q.id::text,clock_timestamp(),evidence.end_day,'referral:'||q.id,'eligible') RETURNING id INTO e;
   INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title,public_note)
    VALUES(e,q.referrer_id,'معرفی عضو فعال','پس از هفت روز فعالیت پیوسته و هفتاد امتیاز فعالیت روزانه');
   tx:=rewards.post_delta(q.referrer_id,'cm154-referral:'||q.id,80,80,0,0,'referral_award',NULL,e,v);
   UPDATE rewards.referrals_cm154 SET state='credited',qualified_from=evidence.start_day,qualified_to=evidence.end_day,award_event_id=e,award_transaction_id=tx WHERE id=q.id;
   INSERT INTO rewards.audit_logs(action,entity_type,entity_id,reason) VALUES('referral.credited','referral',q.id,'Seven consecutive daily activity dates, at least 70 verified points');
   n:=n+1;
  EXCEPTION WHEN OTHERS THEN
   IF NOT EXISTS(SELECT 1 FROM rewards.audit_logs WHERE action='referral.award_retry' AND entity_id=q.id AND created_at>now()-interval '1 day') THEN
    INSERT INTO rewards.audit_logs(action,entity_type,entity_id,reason) VALUES('referral.award_retry','referral',q.id,'Award failed closed; retry required');
   END IF;
  END;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION private.cm154_award_referrals() FROM PUBLIC,anon,authenticated,service_role;

-- Explicit grants (no direct table access, no unauthenticated calls).
DO $$
DECLARE f text;
BEGIN
 FOREACH f IN ARRAY ARRAY['rewards_club_directory(text,integer)','rewards_club_member_profile(text)','rewards_club_avatar_digest(text)',
 'rewards_submit_referral(text)','rewards_my_referrals(integer)','rewards_owner_referrals(integer)','rewards_owner_decide_referral(uuid,boolean,text)'] LOOP
  EXECUTE 'REVOKE ALL ON FUNCTION public.'||f||' FROM PUBLIC,anon,authenticated,service_role';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.'||f||' TO authenticated';
 END LOOP;
END $$;
-- Schedule intentionally not installed by this migration. Separate verified release gate
-- must enable existing pg_cron scheduler after schema, UI, owner controls and avatar service are accepted.

-- Preserve existing history projection and add the new reason key only.
CREATE OR REPLACE FUNCTION public.rewards_my_history_v2(p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(transaction_id uuid, earned bigint, available_change bigint, reserved_change bigint, spent_change bigint, created_at timestamp with time zone, reason_key text, source_key text, event_title text, event_note text, event_date date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid := COALESCE(NULLIF(current_setting('request.jwt.claim.sub', true), ''),
  NULLIF(NULLIF(current_setting('request.jwt.claims', true), '')::jsonb->>'sub', ''))::uuid;
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
  RETURN QUERY
  SELECT t.id,t.delta_earned,t.delta_available,t.delta_reserved,t.delta_spent,t.created_at,
    CASE WHEN e.event_type IN ('daily_activity','profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal','tournament_first_place','tournament_second_place','tournament_third_place','challenge_award','manual_credit','manual_debit','correction','referral_award') THEN e.event_type
         WHEN t.operation_key LIKE 'reward:reserve:%' THEN 'reward_reservation'
         WHEN t.operation_key LIKE 'reward:release:%' THEN 'reward_release'
         WHEN t.operation_key LIKE 'reward:deliver:%' THEN 'reward_delivery'
         ELSE 'other_transaction' END,
    CASE WHEN e.event_type='daily_activity' AND e.source_ref LIKE 'scanner:%' THEN 'scanner'
         WHEN e.event_type='daily_activity' AND e.source_ref ~ '^[0-9a-fA-F-]{36}$' THEN 'telegram'
         WHEN e.event_type IN ('challenge_award','manual_credit','manual_debit') THEN 'owner'
         WHEN e.event_type IN ('tournament_registration','tournament_no_show','tournament_withdrawal','tournament_first_place','tournament_second_place','tournament_third_place') OR (e.event_type='correction' AND e.source_ref LIKE 'official:%') THEN 'tournament'
         WHEN e.event_type='profile_photo' THEN 'profile'
         ELSE NULL::text END,d.public_title,d.public_note,e.activity_date
  FROM rewards.point_transactions t
  LEFT JOIN rewards.activity_events e ON e.id=t.event_id AND e.player_id=t.player_id
  LEFT JOIN rewards.cm113_event_details d ON d.event_id=e.id AND d.player_id=e.player_id
  WHERE EXISTS (SELECT 1 FROM rewards.players p WHERE p.id=t.player_id AND p.auth_user_id=actor AND p.status='active')
     OR EXISTS (SELECT 1 FROM rewards.identity_links l WHERE l.player_id=t.player_id AND l.auth_user_id=actor
      AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp()
      AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()))
  ORDER BY t.created_at DESC,t.id DESC LIMIT p_limit OFFSET p_offset;
END $function$
;
CREATE OR REPLACE FUNCTION private.cm115_owner_member_history(p_player uuid, p_limit integer DEFAULT 6, p_offset integer DEFAULT 0)
 RETURNS TABLE(transaction_id uuid, earned bigint, available_change bigint, reserved_change bigint, spent_change bigint, created_at timestamp with time zone, reason_key text, source_key text, event_title text, event_note text, event_date date)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
declare actor uuid:=private.cm113_assert_owner();
begin
  perform rewards.require_manager_permission(actor,'identity.verify');
  if p_player is null or p_limit is null or p_limit not between 1 and 6 or p_offset is null or p_offset not between 0 and 10000 then
    raise exception 'Invalid member or pagination' using errcode='22023';
  end if;
  return query
  select t.id,t.delta_earned,t.delta_available,t.delta_reserved,t.delta_spent,t.created_at,
    case when e.event_type in ('daily_activity','profile_photo','tournament_registration','tournament_no_show','tournament_withdrawal','tournament_first_place','tournament_second_place','tournament_third_place','challenge_award','manual_credit','manual_debit','correction','referral_award') then e.event_type
         when t.operation_key like 'reward:reserve:%' then 'reward_reservation'
         when t.operation_key like 'reward:release:%' then 'reward_release'
         when t.operation_key like 'reward:deliver:%' then 'reward_delivery'
         else 'other_transaction' end,
    case when e.event_type='daily_activity' and e.source_ref like 'scanner:%' then 'scanner'
         when e.event_type='daily_activity' and e.source_ref ~ '^[0-9a-fA-F-]{36}$' then 'telegram'
         when e.event_type in ('challenge_award','manual_credit','manual_debit') then 'owner'
         when e.event_type in ('tournament_registration','tournament_no_show','tournament_withdrawal','tournament_first_place','tournament_second_place','tournament_third_place') or (e.event_type='correction' and e.source_ref like 'official:%') then 'tournament'
         when e.event_type='profile_photo' then 'profile'
         else null::text end,d.public_title,d.public_note,e.activity_date
  from rewards.point_transactions t
  left join rewards.activity_events e on e.id=t.event_id and e.player_id=t.player_id
  left join rewards.cm113_event_details d on d.event_id=e.id and d.player_id=e.player_id
  where t.player_id=p_player
  order by t.created_at desc,t.id desc limit p_limit offset p_offset;
end $function$
;
