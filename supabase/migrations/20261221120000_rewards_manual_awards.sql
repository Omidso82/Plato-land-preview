BEGIN;
-- CM113-R06 owner-only manual challenge awards and explicit manual point adjustments.
CREATE TABLE rewards.cm113_manual_receipts(
 token uuid PRIMARY KEY,
 player_id uuid NOT NULL REFERENCES rewards.players(id),
 link_id uuid NOT NULL,
 normalized_id text NOT NULL,
 kind text NOT NULL CHECK(kind IN ('challenge_award','manual_credit','manual_debit')),
 requested_points bigint NOT NULL CHECK(requested_points>0),
 applied_points bigint NOT NULL,
 event_date date NOT NULL,
 title text NOT NULL CHECK(length(btrim(title)) BETWEEN 1 AND 200),
 note text NOT NULL CHECK(length(btrim(note)) BETWEEN 1 AND 500),
 actor_id uuid NOT NULL,
 event_id uuid NOT NULL UNIQUE REFERENCES rewards.activity_events(id),
 transaction_id uuid NOT NULL UNIQUE REFERENCES rewards.point_transactions(id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE rewards.cm113_manual_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON rewards.cm113_manual_receipts FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_manual_target(p_plato_id text) RETURNS TABLE(player_id uuid,link_id uuid,normalized_id text,display_name text,available bigint)
LANGUAGE plpgsql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$
DECLARE normalized text:=lower(regexp_replace(btrim(p_plato_id),'^@','')); found_count bigint;
BEGIN
 IF normalized IS NULL OR normalized!~'^[a-z0-9_-]{1,80}$' THEN RAISE EXCEPTION 'Invalid Plato ID' USING ERRCODE='22023'; END IF;
 SELECT count(*) INTO found_count FROM rewards.players p JOIN rewards.identity_links l ON l.player_id=p.id AND l.auth_user_id=p.auth_user_id
 JOIN rewards.auth_account_projection a ON a.id=p.auth_user_id AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
 JOIN rewards.wallets w ON w.player_id=p.id
 WHERE p.status='active' AND l.normalized_id=normalized AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND l.valid_until IS NULL;
 IF found_count<>1 THEN RAISE EXCEPTION 'Active unique profile ID required' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT p.id,l.id,l.normalized_id,coalesce(nullif(btrim(f.display_name),''),l.normalized_id),w.available
 FROM rewards.players p JOIN rewards.identity_links l ON l.player_id=p.id AND l.auth_user_id=p.auth_user_id
 JOIN rewards.auth_account_projection a ON a.id=p.auth_user_id AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())
 JOIN rewards.wallets w ON w.player_id=p.id LEFT JOIN public.profiles f ON f.id=p.auth_user_id
 WHERE p.status='active' AND l.normalized_id=normalized AND l.valid_from<=clock_timestamp() AND l.verified_at<=clock_timestamp() AND l.valid_until IS NULL;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_manual_target(text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.cm113_manual_preview(p_plato_id text,p_kind text,p_points bigint)
RETURNS TABLE(player_id uuid,link_id uuid,plato_id text,display_name text,available bigint,applied bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner();
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('challenge_award','manual_credit','manual_debit') OR p_points IS NULL OR p_points NOT BETWEEN 1 AND 9007199254740991 THEN RAISE EXCEPTION 'Invalid manual scoring request' USING ERRCODE='22023'; END IF;
 RETURN QUERY SELECT t.player_id,t.link_id,t.normalized_id,t.display_name,t.available,
 CASE WHEN p_kind='manual_debit' THEN -least(t.available,p_points) ELSE p_points END FROM private.cm113_manual_target(p_plato_id) t;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_manual_preview(text,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_manual_preview(text,text,bigint) TO authenticated;
CREATE FUNCTION public.rewards_cm113_manual_preview(p_plato_id text,p_kind text,p_points bigint)
RETURNS TABLE(player_id uuid,link_id uuid,plato_id text,display_name text,available bigint,applied bigint)
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT * FROM private.cm113_manual_preview(p_plato_id,p_kind,p_points); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_manual_preview(text,text,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_manual_preview(text,text,bigint) TO authenticated;

CREATE FUNCTION private.cm113_manual_apply(p_token uuid,p_plato_id text,p_kind text,p_points bigint,p_event_date date,p_title text,p_note text,p_expected_player uuid,p_expected_link uuid,p_expected_available bigint)
RETURNS TABLE(outcome text,applied bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='pg_catalog' AS $fn$
DECLARE actor uuid:=private.cm113_assert_owner(); target record; receipt rewards.cm113_manual_receipts%ROWTYPE;
 normalized text:=lower(regexp_replace(btrim(p_plato_id),'^@','')); ekey text; eid uuid; tid uuid; delta bigint; balance_now bigint;
BEGIN
 IF p_token IS NULL OR p_kind IS NULL OR p_kind NOT IN ('challenge_award','manual_credit','manual_debit') OR p_points IS NULL OR p_points NOT BETWEEN 1 AND 9007199254740991 OR normalized IS NULL OR normalized!~'^[a-z0-9_-]{1,80}$'
 OR p_event_date IS NULL OR p_event_date>(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date
 OR nullif(btrim(p_title),'') IS NULL OR length(btrim(p_title))>200 OR nullif(btrim(p_note),'') IS NULL OR length(btrim(p_note))>500
 OR p_expected_player IS NULL OR p_expected_link IS NULL OR p_expected_available IS NULL OR p_expected_available<0
 THEN RAISE EXCEPTION 'Invalid manual scoring request' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cm113.manual:'||p_token::text,0));
 SELECT * INTO receipt FROM rewards.cm113_manual_receipts WHERE token=p_token;
 IF FOUND THEN
  IF ROW(receipt.actor_id,receipt.player_id,receipt.link_id,receipt.normalized_id,receipt.kind,receipt.requested_points,receipt.event_date,receipt.title,receipt.note)
     IS DISTINCT FROM ROW(actor,p_expected_player,p_expected_link,normalized,p_kind,p_points,p_event_date,btrim(p_title),btrim(p_note))
  THEN RAISE EXCEPTION 'Conflicting operation token' USING ERRCODE='23505'; END IF;
  RETURN QUERY SELECT 'duplicate'::text,receipt.applied_points; RETURN;
 END IF;
 IF NOT rewards.report_mode_is_active() THEN RAISE EXCEPTION 'Club inactive' USING ERRCODE='55000'; END IF;
 SELECT * INTO STRICT target FROM private.cm113_manual_target(p_plato_id);
 IF target.player_id IS DISTINCT FROM p_expected_player OR target.link_id IS DISTINCT FROM p_expected_link THEN RAISE EXCEPTION 'Profile changed, preview again' USING ERRCODE='55000'; END IF;
 SELECT available INTO STRICT balance_now FROM rewards.wallets WHERE player_id=target.player_id FOR UPDATE;
 -- Re-resolve after wallet lock; fail closed if identity/balance changed since preview.
 SELECT * INTO STRICT target FROM private.cm113_manual_target(p_plato_id);
 IF target.player_id IS DISTINCT FROM p_expected_player OR target.link_id IS DISTINCT FROM p_expected_link OR balance_now IS DISTINCT FROM p_expected_available THEN RAISE EXCEPTION 'Profile or balance changed, preview again' USING ERRCODE='55000'; END IF;
 -- Lock the actual link to prevent concurrent transfer during the ledger write.
 PERFORM 1 FROM rewards.identity_links WHERE id=p_expected_link AND player_id=p_expected_player AND valid_until IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Profile changed, preview again' USING ERRCODE='55000'; END IF;
 PERFORM 1 FROM rewards.players p JOIN rewards.auth_account_projection a ON a.id=p.auth_user_id
 WHERE p.id=p_expected_player AND p.status='active' AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp()) FOR SHARE OF p,a;
 IF NOT FOUND THEN RAISE EXCEPTION 'Profile changed, preview again' USING ERRCODE='55000'; END IF;
 delta:=CASE WHEN p_kind='manual_debit' THEN -least(balance_now,p_points) ELSE p_points END;
 ekey:=CASE WHEN p_kind='challenge_award' THEN 'challenge:'||p_event_date::text||':'||lower(btrim(p_title)) ELSE 'owner:'||p_token::text END;
 INSERT INTO rewards.activity_events(player_id,event_type,event_key,occurred_at,activity_date,source_ref,status)
 VALUES(p_expected_player,p_kind,ekey,clock_timestamp(),p_event_date,'owner-manual:'||p_token,'eligible')
 ON CONFLICT(player_id,event_type,event_key) DO NOTHING RETURNING id INTO eid;
 IF eid IS NULL THEN RAISE EXCEPTION 'Challenge award already recorded for this player and date' USING ERRCODE='23505'; END IF;
 INSERT INTO rewards.cm113_event_details(event_id,player_id,public_title,public_note) VALUES(eid,p_expected_player,btrim(p_title),btrim(p_note));
 tid:=rewards.post_delta(p_expected_player,'cm113-manual:'||p_token,delta,delta,0,0,p_kind,actor,eid,NULL);
 INSERT INTO rewards.cm113_manual_receipts(token,player_id,link_id,normalized_id,kind,requested_points,applied_points,event_date,title,note,actor_id,event_id,transaction_id)
 VALUES(p_token,p_expected_player,p_expected_link,normalized,p_kind,p_points,delta,p_event_date,btrim(p_title),btrim(p_note),actor,eid,tid);
 INSERT INTO rewards.audit_logs(actor_id,action,entity_type,entity_id,reason,details)
 VALUES(actor,'cm113.manual.apply','point_transaction',tid,btrim(p_note),jsonb_build_object('kind',p_kind,'requested_points',p_points,'applied_points',delta,'event_date',p_event_date));
 RETURN QUERY SELECT 'applied'::text,delta;
END $fn$;
REVOKE ALL ON FUNCTION private.cm113_manual_apply(uuid,text,text,bigint,date,text,text,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.cm113_manual_apply(uuid,text,text,bigint,date,text,text,uuid,uuid,bigint) TO authenticated;
CREATE FUNCTION public.rewards_cm113_manual_apply(p_token uuid,p_plato_id text,p_kind text,p_points bigint,p_event_date date,p_title text,p_note text,p_expected_player uuid,p_expected_link uuid,p_expected_available bigint)
RETURNS TABLE(outcome text,applied bigint)
LANGUAGE sql SECURITY INVOKER SET search_path='pg_catalog' AS $fn$ SELECT * FROM private.cm113_manual_apply(p_token,p_plato_id,p_kind,p_points,p_event_date,p_title,p_note,p_expected_player,p_expected_link,p_expected_available); $fn$;
REVOKE ALL ON FUNCTION public.rewards_cm113_manual_apply(uuid,text,text,bigint,date,text,text,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.rewards_cm113_manual_apply(uuid,text,text,bigint,date,text,text,uuid,uuid,bigint) TO authenticated;
COMMIT;
