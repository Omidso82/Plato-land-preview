BEGIN;
-- R07: trusted server-side R2 attestation, strictly service-role RPC boundary.
CREATE TABLE rewards.cm113_photo_receipts(
 auth_user_id uuid PRIMARY KEY,
 player_id uuid NOT NULL UNIQUE REFERENCES rewards.players(id),
 object_key text NOT NULL,
 object_size integer NOT NULL CHECK(object_size BETWEEN 1 AND 2097152),
 content_type text NOT NULL CHECK(content_type IN ('image/jpeg','image/png','image/webp')),
 event_id uuid NOT NULL UNIQUE REFERENCES rewards.activity_events(id),
 verified_at timestamptz NOT NULL,
 verified_by uuid NOT NULL
);
ALTER TABLE rewards.cm113_photo_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.cm113_photo_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_photo_authorize(p_actor uuid,p_bulk boolean) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
BEGIN
 IF p_actor IS NULL OR p_bulk IS NULL OR NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection a WHERE a.id=p_actor AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())) THEN
  RAISE EXCEPTION 'Active confirmed account required' USING ERRCODE='42501';
 END IF;
 IF p_bulk AND (NOT EXISTS(SELECT 1 FROM public.user_roles u WHERE u.user_id=p_actor AND u.role='owner') OR NOT EXISTS(SELECT 1 FROM rewards.manager_permissions p WHERE p.auth_user_id=p_actor AND p.permission_key='rules.manage' AND p.revoked_at IS NULL AND p.granted_at<=clock_timestamp())) THEN
  RAISE EXCEPTION 'Owner required' USING ERRCODE='42501';
 END IF;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_photo_authorize(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;

-- Only the trusted Edge Function, after verifying the caller via Auth, can invoke this.
-- Public entry points are service-role-only because that role has no private-schema USAGE.
CREATE FUNCTION public.rewards_cm113_photo_targets(p_actor uuid,p_bulk boolean,p_after uuid DEFAULT NULL)
RETURNS TABLE(account_id uuid,object_key text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
BEGIN
 PERFORM private.cm113_photo_authorize(p_actor,p_bulk);
 IF NOT rewards.report_mode_is_active() OR NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE rule_key='profile_photo' AND enabled) THEN RETURN; END IF;
 RETURN QUERY SELECT f.id,f.avatar_url FROM public.profiles f
 JOIN rewards.players m ON m.auth_user_id=f.id AND m.status='active'
 JOIN rewards.auth_account_projection a ON a.id=f.id AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
 WHERE (p_bulk OR f.id=p_actor) AND (p_after IS NULL OR f.id>p_after)
 AND f.avatar_url ~ ('^plato-land/accounts/'||f.id::text||'/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$')
 AND NOT EXISTS(SELECT 1 FROM rewards.cm113_photo_receipts r WHERE r.auth_user_id=f.id OR r.player_id=m.id)
 AND NOT EXISTS(SELECT 1 FROM rewards.point_transactions t JOIN rewards.scoring_rule_versions v ON v.id=t.rule_version_id JOIN rewards.scoring_rules r ON r.id=v.rule_id WHERE t.player_id=m.id AND r.rule_key='profile_photo')
 ORDER BY f.id LIMIT 25;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_photo_targets(uuid,boolean,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_photo_targets(uuid,boolean,uuid) TO service_role;

CREATE FUNCTION public.rewards_cm113_photo_credit(p_actor uuid,p_account uuid,p_key text,p_size integer,p_type text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE f record; mid uuid; n bigint; eid uuid; result text; at_time timestamptz;
BEGIN
 PERFORM private.cm113_photo_authorize(p_actor,p_account IS DISTINCT FROM p_actor);
 IF p_account IS NULL OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 2097152 OR p_key IS NULL OR
 p_key !~ ('^plato-land/accounts/'||p_account::text||'/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$') OR
 p_type IS DISTINCT FROM (CASE right(p_key,3) WHEN 'jpg' THEN 'image/jpeg' WHEN 'png' THEN 'image/png' ELSE 'image/webp' END)
 THEN RAISE EXCEPTION 'Invalid verified photo metadata' USING ERRCODE='22023'; END IF;
 IF NOT rewards.report_mode_is_active() THEN RETURN 'inactive'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.scoring_rules WHERE rule_key='profile_photo' AND enabled) THEN RETURN 'rule_disabled'; END IF;
 SELECT id,plato_id,avatar_url INTO f FROM public.profiles WHERE id=p_account FOR SHARE;
 IF NOT FOUND OR f.avatar_url IS DISTINCT FROM p_key THEN RETURN 'changed'; END IF;
 IF EXISTS(SELECT 1 FROM rewards.cm113_photo_receipts WHERE auth_user_id=p_account) THEN RETURN 'duplicate'; END IF;
 at_time:=clock_timestamp();
 SELECT count(*) INTO n FROM rewards.players m JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=m.auth_user_id JOIN rewards.auth_account_projection a ON a.id=m.auth_user_id
 WHERE m.auth_user_id=p_account AND m.status='active' AND l.normalized_id=lower(btrim(f.plato_id)) AND l.valid_from<=at_time AND l.verified_at<=at_time AND l.valid_until IS NULL AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=at_time);
 IF n<>1 THEN RETURN 'unlinked'; END IF;
 SELECT m.id INTO STRICT mid FROM rewards.players m JOIN rewards.identity_links l ON l.player_id=m.id AND l.auth_user_id=m.auth_user_id
 WHERE m.auth_user_id=p_account AND m.status='active' AND l.normalized_id=lower(btrim(f.plato_id)) AND l.valid_from<=at_time AND l.verified_at<=at_time AND l.valid_until IS NULL;
 IF EXISTS(SELECT 1 FROM rewards.cm113_photo_receipts WHERE player_id=mid) THEN RETURN 'duplicate'; END IF;
 INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
 VALUES(mid,'profile_photo','first-photo',at_time,(at_time AT TIME ZONE 'Asia/Tehran')::date,'r2-photo:'||p_account,'eligible')
 ON CONFLICT(player_id,event_type,event_key) DO NOTHING RETURNING id INTO eid;
 IF eid IS NULL THEN
  SELECT id INTO STRICT eid FROM rewards.activity_events WHERE player_id=mid AND event_type='profile_photo' AND event_key='first-photo';
  IF EXISTS(SELECT 1 FROM rewards.point_transactions WHERE operation_key='cm113-event:'||eid) THEN RETURN 'duplicate'; END IF;
  -- Do not score an unknown historical receipt.
  RAISE EXCEPTION 'Existing uncredited photo event requires review' USING ERRCODE='55000';
 END IF;
 INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title) VALUES(eid,mid,'اولین عکس پروفایل');
 SELECT outcome INTO result FROM rewards.cm113_score_trusted_event(eid);
 IF result NOT IN ('applied','duplicate') THEN RAISE EXCEPTION 'Photo not credited' USING ERRCODE='55000'; END IF;
 INSERT INTO rewards.cm113_photo_receipts(auth_user_id,player_id,object_key,object_size,content_type,event_id,verified_at,verified_by)
 VALUES(p_account,mid,p_key,p_size,p_type,eid,at_time,p_actor);
 RETURN CASE WHEN result='applied' THEN 'credited' ELSE 'duplicate' END;
END $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_photo_credit(uuid,uuid,text,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_photo_credit(uuid,uuid,text,integer,text) TO service_role;
COMMIT;
