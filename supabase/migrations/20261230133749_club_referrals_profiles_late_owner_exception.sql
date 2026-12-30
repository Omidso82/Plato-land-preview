-- Owner-confirmed late referral; ordinary approval and award schedule remain unchanged.
BEGIN;
CREATE FUNCTION public.rewards_owner_approve_late_referral(p_referral uuid,p_reason text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $$
DECLARE actor uuid:=rewards.cm154_require_owner(); q rewards.referrals_cm154%ROWTYPE; target uuid;
BEGIN
 IF p_referral IS NULL OR length(coalesce(btrim(p_reason),'')) NOT BETWEEN 1 AND 300 THEN RAISE EXCEPTION 'Decision reason required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.cm154.referral.approval',0));
 SELECT * INTO STRICT q FROM rewards.referrals_cm154 WHERE id=p_referral FOR UPDATE;
 IF q.state<>'pending' THEN RAISE EXCEPTION 'Referral already decided'; END IF;
 IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club paused'; END IF;
 SELECT member_id INTO STRICT target FROM rewards.cm154_members() WHERE normalized_id=q.invited_normalized_id;
 IF target=q.referrer_id OR NOT EXISTS(SELECT 1 FROM rewards.cm154_members() WHERE member_id=q.referrer_id) THEN RAISE EXCEPTION 'Ineligible identity'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.activity_events e JOIN rewards.point_transactions t ON t.event_id=e.id AND t.player_id=e.player_id
  WHERE e.player_id=target AND e.event_type='daily_activity' AND t.delta_earned>0 AND (t.created_at<q.requested_at OR e.activity_date<(q.requested_at AT TIME ZONE 'Asia/Tehran')::date)) THEN RAISE EXCEPTION 'Normal referral approval required'; END IF;
 -- requested_at deliberately remains unchanged. Existing evidence and scheduler
 -- enforce seven consecutive days, >=70 verified post-request points, one 80-point award.
 UPDATE rewards.referrals_cm154 SET state='approved',invited_id=target,decision_at=clock_timestamp(),decided_by=actor,decision_reason=btrim(p_reason) WHERE id=q.id;
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason) VALUES(actor,'referral.approved_late_exception','referral',q.id,btrim(p_reason));
 RETURN 'approved';
END $$;
REVOKE ALL ON FUNCTION public.rewards_owner_approve_late_referral(uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_owner_approve_late_referral(uuid,text) TO authenticated;
COMMIT;
