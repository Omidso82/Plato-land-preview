-- Additive, read-only owner RPC. No writes or award/scheduler changes.
CREATE FUNCTION public.rewards_owner_referrals_progress(p_offset integer DEFAULT 0)
RETURNS TABLE(referral_id uuid,referrer_name text,referrer_plato_id text,invited_plato_id text,invited_name text,requested_at timestamptz,state text,ready_to_approve boolean,qualified_from date,qualified_to date,streak_days integer,activity_points bigint,qualified boolean,award_points bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
BEGIN
 PERFORM rewards.cm154_require_owner();
 IF p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 10000 THEN RAISE EXCEPTION 'Invalid pagination'; END IF;
 RETURN QUERY
 SELECT b.referral_id,b.referrer_name,b.referrer_plato_id,b.invited_plato_id,b.invited_name,b.requested_at,b.state,b.ready_to_approve,b.qualified_from,b.qualified_to,
  CASE WHEN b.state='credited' THEN 7 WHEN b.state='approved' THEN CASE WHEN ev.start_day IS NOT NULL THEN 7 ELSE coalesce(cur.days,0) END END,
  CASE WHEN b.state='credited' THEN 70::bigint WHEN b.state='approved' THEN coalesce(ev.points,cur.points,0::bigint) END,
  CASE WHEN b.state='credited' THEN true WHEN b.state='approved' THEN ev.start_day IS NOT NULL END,
  CASE WHEN b.state='credited' THEN tx.delta_earned ELSE 0::bigint END
 FROM public.rewards_owner_referrals(p_offset) b
 JOIN rewards.referrals_cm154 q ON q.id=b.referral_id
 LEFT JOIN rewards.point_transactions tx ON tx.id=q.award_transaction_id AND tx.player_id=q.referrer_id AND b.state='credited'
 LEFT JOIN LATERAL (
  SELECT x.* FROM rewards.cm154_referral_evidence(q.invited_id,q.requested_at) x WHERE b.state='approved'
 ) ev ON true
 LEFT JOIN LATERAL (
  WITH days AS (
   SELECT e.activity_date AS activity_day,sum(t.delta_earned)::bigint AS points
   FROM rewards.activity_events e JOIN rewards.point_transactions t ON t.event_id=e.id AND t.player_id=e.player_id
   JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.scoring_rules r ON r.id=v.rule_id AND r.rule_key='daily_activity'
   WHERE b.state='approved' AND ev.start_day IS NULL AND e.player_id=q.invited_id AND e.event_type='daily_activity' AND e.status='eligible'
    AND e.activity_date>=(q.requested_at AT TIME ZONE 'Asia/Tehran')::date AND e.activity_date<=(now() AT TIME ZONE 'Asia/Tehran')::date
    AND t.created_at>=q.requested_at AND NOT EXISTS(SELECT 1 FROM rewards.late_event_reviews lr WHERE lr.event_id=e.id AND lr.rejected_at IS NOT NULL)
   GROUP BY e.activity_date HAVING sum(t.delta_earned)>0
  ), islands AS (
   SELECT activity_day,days.points,activity_day-row_number() OVER(ORDER BY activity_day)::integer AS grp FROM days
  ), recent AS (
   SELECT grp FROM islands GROUP BY grp HAVING max(activity_day)>=(now() AT TIME ZONE 'Asia/Tehran')::date-1 ORDER BY max(activity_day) DESC LIMIT 1
  ), last_seven AS (
   SELECT i.points FROM islands i JOIN recent r ON r.grp=i.grp ORDER BY i.activity_day DESC LIMIT 7
  )
  SELECT count(*)::integer AS days,sum(last_seven.points)::bigint AS points FROM last_seven
 ) cur ON true
 ORDER BY CASE b.state WHEN 'pending' THEN 0 WHEN 'approved' THEN 1 ELSE 2 END,b.requested_at DESC,b.referral_id;
END $$;
REVOKE ALL ON FUNCTION public.rewards_owner_referrals_progress(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_owner_referrals_progress(integer) TO authenticated;
