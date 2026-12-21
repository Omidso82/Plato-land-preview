-- CM110: profile is the single club identity source. No score, wallet, report,
-- prize, Telegram, account or membership mutation. History begins at actual sync.
BEGIN;
CREATE UNIQUE INDEX profiles_club_normalized_plato_id
  ON public.profiles ((lower(regexp_replace(btrim(plato_id),'^@',''))));
ALTER TABLE public.profiles ADD CONSTRAINT profiles_club_plato_id_valid CHECK (
  length(regexp_replace(btrim(plato_id),'^@','')) BETWEEN 1 AND 80
  AND left(regexp_replace(btrim(plato_id),'^@',''),1)<>'@'
  AND regexp_replace(btrim(plato_id),'^@','') !~ '[[:space:][:cntrl:]]'
);

CREATE ROLE rewards_profile_identity_writer NOLOGIN NOINHERIT NOBYPASSRLS;
GRANT rewards_profile_identity_writer TO postgres;
GRANT USAGE ON SCHEMA public,rewards,rewards_private TO rewards_profile_identity_writer;
GRANT CREATE ON SCHEMA rewards_private TO rewards_profile_identity_writer;
GRANT SELECT(id,plato_id) ON public.profiles TO rewards_profile_identity_writer;
GRANT SELECT(id,auth_user_id,status) ON rewards.players TO rewards_profile_identity_writer;
GRANT SELECT(id,email_confirmed_at,deleted_at,banned_until) ON rewards.auth_account_projection TO rewards_profile_identity_writer;
GRANT SELECT(player_id,status) ON rewards.reward_requests TO rewards_profile_identity_writer;
GRANT SELECT ON rewards.identity_links TO rewards_profile_identity_writer;
GRANT INSERT(player_id,auth_user_id,plato_id,valid_from,verified_at),UPDATE(valid_until) ON rewards.identity_links TO rewards_profile_identity_writer;
GRANT INSERT(actor_id,action,entity_type,entity_id,reason,details) ON rewards.audit_logs TO rewards_profile_identity_writer;
CREATE POLICY cm110_profile_read ON public.profiles FOR SELECT TO rewards_profile_identity_writer USING (true);
CREATE POLICY cm110_member_read ON rewards.players FOR SELECT TO rewards_profile_identity_writer USING (true);
CREATE POLICY cm110_auth_read ON rewards.auth_account_projection FOR SELECT TO rewards_profile_identity_writer USING (true);
CREATE POLICY cm110_requests_read ON rewards.reward_requests FOR SELECT TO rewards_profile_identity_writer USING (true);
CREATE POLICY cm110_links_read ON rewards.identity_links FOR SELECT TO rewards_profile_identity_writer USING (true);
CREATE POLICY cm110_links_insert ON rewards.identity_links FOR INSERT TO rewards_profile_identity_writer WITH CHECK (
 valid_until IS NULL AND valid_from=verified_at AND EXISTS (
  SELECT 1 FROM public.profiles p JOIN rewards.players m ON m.auth_user_id=p.id
  JOIN rewards.auth_account_projection a ON a.id=p.id
  WHERE p.id=identity_links.auth_user_id AND m.id=identity_links.player_id AND m.status='active'
   AND a.email_confirmed_at IS NOT NULL AND a.deleted_at IS NULL
   AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
   AND lower(regexp_replace(btrim(p.plato_id),'^@',''))=lower(btrim(identity_links.plato_id))
 )
);
CREATE POLICY cm110_links_close ON rewards.identity_links FOR UPDATE TO rewards_profile_identity_writer
  USING (valid_until IS NULL) WITH CHECK (valid_until IS NOT NULL AND valid_until>valid_from);
CREATE POLICY cm110_audit ON rewards.audit_logs FOR INSERT TO rewards_profile_identity_writer
  WITH CHECK (entity_type='identity_link' AND action IN ('profile_identity.link','profile_identity.close'));

CREATE FUNCTION rewards_private.sync_profile_identity(p_auth uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
DECLARE raw_id text; canonical_id text; member_id uuid; current_link rewards.identity_links%ROWTYPE;
 stamp timestamptz; new_link uuid; actor uuid;
BEGIN
 IF p_auth IS NULL THEN RETURN; END IF;
 -- Matches the existing auth-sync transaction lock; serialize all identity mutations.
 PERFORM pg_advisory_xact_lock(hashtextextended('rewards.identity_links',0));
 SELECT regexp_replace(btrim(p.plato_id),'^@','') INTO raw_id FROM public.profiles p WHERE p.id=p_auth;
 canonical_id:=lower(raw_id);
 IF raw_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM rewards.identity_links l
   WHERE lower(regexp_replace(btrim(l.plato_id),'^@',''))=canonical_id AND l.auth_user_id<>p_auth
 ) THEN RAISE EXCEPTION 'Plato ID already belongs to another profile history' USING ERRCODE='23505'; END IF;
 SELECT m.id INTO member_id FROM rewards.players m JOIN rewards.auth_account_projection a ON a.id=m.auth_user_id
 WHERE m.auth_user_id=p_auth AND m.status='active' AND a.email_confirmed_at IS NOT NULL
 AND a.deleted_at IS NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp());
 SELECT l.* INTO current_link FROM rewards.identity_links l WHERE l.auth_user_id=p_auth AND l.valid_until IS NULL FOR UPDATE;
 IF current_link.id IS NOT NULL AND member_id=current_link.player_id AND canonical_id=current_link.normalized_id THEN RETURN; END IF;
 -- Delivery uses the current linked ID. Do not redirect an open reward request.
 IF current_link.id IS NOT NULL AND raw_id IS NOT NULL AND canonical_id IS DISTINCT FROM current_link.normalized_id
   AND EXISTS(SELECT 1 FROM rewards.reward_requests r WHERE r.player_id=current_link.player_id AND r.status IN ('pending','approved'))
 THEN RAISE EXCEPTION 'تا پایان درخواست جایزه، تغییر Plato ID ممکن نیست.' USING ERRCODE='23514'; END IF;
 actor:=COALESCE(NULLIF(current_setting('request.jwt.claim.sub',true),''),
   NULLIF(NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',''))::uuid;
 stamp:=clock_timestamp();
 IF current_link.id IS NOT NULL THEN
   IF stamp<=current_link.valid_from THEN RAISE EXCEPTION 'Invalid identity interval'; END IF;
   UPDATE rewards.identity_links SET valid_until=stamp WHERE id=current_link.id;
   INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
   VALUES(actor,'profile_identity.close','identity_link',current_link.id,'Profile or eligibility changed',jsonb_build_object('auth_user_id',p_auth));
 END IF;
 IF raw_id IS NOT NULL AND member_id IS NOT NULL THEN
   INSERT INTO rewards.identity_links(player_id,auth_user_id,plato_id,valid_from,verified_at)
   VALUES(member_id,p_auth,raw_id,stamp,stamp) RETURNING id INTO new_link;
   INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
   VALUES(actor,'profile_identity.link','identity_link',new_link,'Authoritative site profile per owner policy; not external Plato ownership proof',jsonb_build_object('auth_user_id',p_auth,'source','profiles'));
 END IF;
END $$;
ALTER FUNCTION rewards_private.sync_profile_identity(uuid) OWNER TO rewards_profile_identity_writer;
REVOKE ALL ON FUNCTION rewards_private.sync_profile_identity(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION rewards_private.sync_profile_identity_trigger()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog' AS $$
BEGIN
 IF TG_TABLE_SCHEMA='public' AND TG_TABLE_NAME='profiles' THEN
  IF TG_OP='DELETE' THEN PERFORM rewards_private.sync_profile_identity(OLD.id); RETURN OLD; END IF;
  IF TG_OP='UPDATE' AND NEW.id IS DISTINCT FROM OLD.id THEN PERFORM rewards_private.sync_profile_identity(OLD.id); END IF;
  PERFORM rewards_private.sync_profile_identity(NEW.id); RETURN NEW;
 ELSIF TG_TABLE_SCHEMA='rewards' AND TG_TABLE_NAME='players' THEN
  IF TG_OP='DELETE' THEN PERFORM rewards_private.sync_profile_identity(OLD.auth_user_id); RETURN OLD; END IF;
  IF TG_OP='UPDATE' AND NEW.auth_user_id IS DISTINCT FROM OLD.auth_user_id THEN
    PERFORM rewards_private.sync_profile_identity(OLD.auth_user_id);
  END IF;
  PERFORM rewards_private.sync_profile_identity(NEW.auth_user_id); RETURN NEW;
 END IF;
 RAISE EXCEPTION 'Unexpected identity trigger source';
END $$;
ALTER FUNCTION rewards_private.sync_profile_identity_trigger() OWNER TO rewards_profile_identity_writer;
REVOKE ALL ON FUNCTION rewards_private.sync_profile_identity_trigger() FROM PUBLIC,anon,authenticated,service_role;
REVOKE CREATE ON SCHEMA rewards_private FROM rewards_profile_identity_writer;

-- Refuse an inconsistent legacy link instead of overriding its ownership.
DO $$ BEGIN
 IF EXISTS (
   SELECT 1 FROM rewards.identity_links l
   LEFT JOIN public.profiles p ON p.id=l.auth_user_id
   LEFT JOIN rewards.players m ON m.id=l.player_id
   WHERE l.valid_until IS NULL AND (p.id IS NULL OR m.auth_user_id IS DISTINCT FROM l.auth_user_id
       OR lower(regexp_replace(btrim(p.plato_id),'^@','')) IS DISTINCT FROM l.normalized_id)
 ) THEN RAISE EXCEPTION 'Legacy identity conflict requires owner review'; END IF;
END $$;

CREATE TRIGGER cm110_profile_identity_sync AFTER INSERT OR UPDATE OF id,plato_id OR DELETE ON public.profiles
 FOR EACH ROW EXECUTE FUNCTION rewards_private.sync_profile_identity_trigger();
CREATE TRIGGER cm110_member_identity_sync AFTER INSERT OR UPDATE OF auth_user_id,status OR DELETE ON rewards.players
 FOR EACH ROW EXECUTE FUNCTION rewards_private.sync_profile_identity_trigger();

-- Remove the redundant challenge RPC paths, retain the history and its read-only queue.
REVOKE EXECUTE ON FUNCTION public.rewards_request_identity_verification(text) FROM PUBLIC,anon,authenticated,service_role;
REVOKE EXECUTE ON FUNCTION public.rewards_verify_identity(uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

DO $$ DECLARE x record; BEGIN
 FOR x IN SELECT p.id FROM public.profiles p ORDER BY p.id LOOP
   PERFORM rewards_private.sync_profile_identity(x.id);
 END LOOP;
END $$;
COMMIT;
