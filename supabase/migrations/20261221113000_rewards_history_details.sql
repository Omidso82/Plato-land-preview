BEGIN;
GRANT SELECT (id,player_id,event_type,source_ref) ON rewards.activity_events TO rewards_api_reader;
CREATE POLICY cm113_history_own_event ON rewards.activity_events FOR SELECT TO rewards_api_reader USING (
 EXISTS(SELECT 1 FROM rewards.players p WHERE p.id=activity_events.player_id AND p.status='active' AND p.auth_user_id=COALESCE(NULLIF(current_setting('request.jwt.claim.sub',true),''),NULLIF(NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',''))::uuid)
 OR EXISTS(SELECT 1 FROM rewards.identity_links l WHERE l.player_id=activity_events.player_id AND l.auth_user_id=COALESCE(NULLIF(current_setting('request.jwt.claim.sub',true),''),NULLIF(NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',''))::uuid AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()))
);
GRANT CREATE ON SCHEMA public TO rewards_api_reader;
CREATE OR REPLACE FUNCTION public.rewards_my_history_v2(p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(transaction_id uuid, earned bigint, available_change bigint, reserved_change bigint, spent_change bigint, created_at timestamp with time zone, reason_key text, source_key text)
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
    CASE WHEN e.event_type='daily_activity' THEN 'daily_activity'
         WHEN t.operation_key LIKE 'reward:reserve:%' THEN 'reward_reservation'
         WHEN t.operation_key LIKE 'reward:release:%' THEN 'reward_release'
         WHEN t.operation_key LIKE 'reward:deliver:%' THEN 'reward_delivery'
         ELSE 'other_transaction' END,
    CASE WHEN e.event_type='daily_activity' AND e.source_ref LIKE 'scanner:%' THEN 'scanner'
         WHEN e.event_type='daily_activity' AND e.source_ref ~ '^[0-9a-fA-F-]{36}
  WHERE EXISTS (SELECT 1 FROM rewards.players p WHERE p.id=t.player_id AND p.auth_user_id=actor AND p.status='active')
     OR EXISTS (SELECT 1 FROM rewards.identity_links l WHERE l.player_id=t.player_id AND l.auth_user_id=actor
      AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp()
      AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()))
  ORDER BY t.created_at DESC,t.id DESC LIMIT p_limit OFFSET p_offset;
END $function$
 THEN 'telegram'
         ELSE NULL::text END
  FROM rewards.point_transactions t
  LEFT JOIN rewards.activity_events e ON e.id=t.event_id AND e.player_id=t.player_id
  WHERE EXISTS (SELECT 1 FROM rewards.players p WHERE p.id=t.player_id AND p.auth_user_id=actor AND p.status='active')
     OR EXISTS (SELECT 1 FROM rewards.identity_links l WHERE l.player_id=t.player_id AND l.auth_user_id=actor
      AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp()
      AND (l.valid_until IS NULL OR l.valid_until>clock_timestamp()))
  ORDER BY t.created_at DESC,t.id DESC LIMIT p_limit OFFSET p_offset;
END $function$

;
ALTER FUNCTION public.rewards_my_history_v2(integer,integer) OWNER TO rewards_api_reader;
REVOKE ALL ON FUNCTION public.rewards_my_history_v2(integer,integer) FROM PUBLIC,anon,service_role,authenticated;
GRANT EXECUTE ON FUNCTION public.rewards_my_history_v2(integer,integer) TO authenticated;
REVOKE CREATE ON SCHEMA public FROM rewards_api_reader;
COMMIT;
