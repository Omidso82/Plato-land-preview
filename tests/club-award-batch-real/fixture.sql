-- ISOLATED TEST ONLY. Exact read-only captured CM113 function bodies, synthetic dependency tables and fake identities.
-- This does not emulate signature verification by the deployed API gateway. Never apply to live.
\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE SCHEMA rewards;
CREATE TABLE public.user_roles(user_id uuid, role text);
CREATE TABLE public.profiles(id uuid PRIMARY KEY,display_name text);
CREATE TABLE rewards.auth_account_projection(id uuid PRIMARY KEY,created_at timestamptz NOT NULL DEFAULT now(),banned_until timestamptz,email_confirmed_at timestamptz,deleted_at timestamptz);
CREATE TABLE rewards.players(id uuid PRIMARY KEY,created_at timestamptz NOT NULL DEFAULT now(),status text NOT NULL,auth_user_id uuid NOT NULL);
CREATE TABLE rewards.identity_links(id uuid PRIMARY KEY,player_id uuid NOT NULL,auth_user_id uuid NOT NULL,plato_id text NOT NULL,normalized_id text NOT NULL,valid_from timestamptz NOT NULL,valid_until timestamptz,verified_at timestamptz NOT NULL);
CREATE TABLE rewards.wallets(player_id uuid PRIMARY KEY,lifetime_earned bigint NOT NULL,available bigint NOT NULL,reserved bigint NOT NULL DEFAULT 0,spent bigint NOT NULL DEFAULT 0,updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE rewards.activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid NOT NULL,event_type text NOT NULL,event_key text NOT NULL,occurred_at timestamptz,activity_date date,source_ref text,status text,UNIQUE(player_id,event_type,event_key));
CREATE TABLE rewards.cm113_event_details(event_id uuid PRIMARY KEY,player_id uuid,public_title text,public_note text);
CREATE TABLE rewards.point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),player_id uuid,operation_key text UNIQUE NOT NULL,delta_earned bigint,delta_available bigint,delta_reserved bigint,delta_spent bigint,reason text,actor_id uuid,event_id uuid,rule_version_id uuid,created_at timestamptz DEFAULT now());
CREATE TABLE rewards.cm113_manual_receipts(token uuid PRIMARY KEY,player_id uuid NOT NULL,link_id uuid NOT NULL,normalized_id text,kind text,requested_points bigint,applied_points bigint,event_date date,title text,note text,actor_id uuid NOT NULL,event_id uuid,transaction_id uuid,created_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE rewards.audit_logs(id uuid DEFAULT gen_random_uuid() PRIMARY KEY,actor_id uuid,action text,entity_type text,entity_id uuid,reason text NOT NULL CHECK(btrim(reason)<>''),details jsonb DEFAULT '{}'::jsonb);
CREATE TABLE rewards.system_settings(id integer PRIMARY KEY,mode text NOT NULL);
CREATE TABLE rewards.manager_permissions(auth_user_id uuid,permission_key text,granted_at timestamptz NOT NULL,revoked_at timestamptz);
INSERT INTO rewards.system_settings VALUES(1,'active');
INSERT INTO rewards.auth_account_projection(id,email_confirmed_at) VALUES
 ('00000000-0000-0000-0000-000000000091',now()-interval '1 day'),
 ('00000000-0000-0000-0000-000000000092',now()-interval '1 day'),
 ('00000000-0000-0000-0000-000000000099',now()-interval '1 day');
INSERT INTO public.user_roles VALUES('00000000-0000-0000-0000-000000000099','owner');
INSERT INTO rewards.manager_permissions VALUES('00000000-0000-0000-0000-000000000099','rules.manage',now()-interval '1 day',NULL);
INSERT INTO public.profiles VALUES('00000000-0000-0000-0000-000000000091','Synthetic one'),('00000000-0000-0000-0000-000000000092','Synthetic two');
INSERT INTO rewards.players(id,status,auth_user_id) VALUES('00000000-0000-0000-0000-000000000001','active','00000000-0000-0000-0000-000000000091'),('00000000-0000-0000-0000-000000000002','active','00000000-0000-0000-0000-000000000092');
INSERT INTO rewards.identity_links(id,player_id,auth_user_id,plato_id,normalized_id,valid_from,verified_at) VALUES
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000091','synthetic_one','synthetic_one',now()-interval '1 day',now()-interval '1 day'),
('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000092','synthetic_two','synthetic_two',now()-interval '1 day',now()-interval '1 day');
INSERT INTO rewards.wallets(player_id,lifetime_earned,available) VALUES('00000000-0000-0000-0000-000000000001',30,30),('00000000-0000-0000-0000-000000000002',40,40);
-- Exact production function body snapshots, with no production rows.
CREATE OR REPLACE FUNCTION auth.uid()
 RETURNS uuid
 LANGUAGE sql
 STABLE
AS $function$
  select 
  coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$function$;

CREATE OR REPLACE FUNCTION private.has_role(required_roles text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1
    from public.user_roles r
    where r.user_id = (select auth.uid())
      and r.role = any(required_roles)
  );
$function$;

CREATE OR REPLACE FUNCTION rewards.current_actor()
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
 SELECT COALESCE(NULLIF(current_setting('request.jwt.claim.sub',true),''),
   NULLIF(NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',''))::uuid
$function$;

CREATE OR REPLACE FUNCTION rewards.session_account_exists(p_actor uuid)
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$ SELECT p_actor IS NOT NULL AND p_actor=rewards.current_actor() AND EXISTS(SELECT 1 FROM rewards.auth_account_projection WHERE id=p_actor AND (banned_until IS NULL OR banned_until<=clock_timestamp())) $function$;

CREATE OR REPLACE FUNCTION rewards.require_manager_permission(p_actor uuid, p_permission text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
 IF p_actor IS NULL OR coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub'))::uuid IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'Actor mismatch'; END IF;
 PERFORM 1 WHERE rewards.session_account_exists(p_actor);
 IF NOT FOUND THEN RAISE EXCEPTION 'Account missing'; END IF;
 PERFORM 1 FROM rewards.manager_permissions WHERE auth_user_id=p_actor AND permission_key=p_permission AND revoked_at IS NULL AND granted_at<=clock_timestamp() FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Permission denied'; END IF;
END; $function$;

CREATE OR REPLACE FUNCTION rewards.report_mode_is_active()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE active boolean;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('rewards.system.mode',0));
  SELECT (mode='active') INTO active FROM rewards.system_settings WHERE id=1;
  RETURN coalesce(active,false);
END;
$function$;

CREATE OR REPLACE FUNCTION rewards.post_delta(p_player uuid, p_key text, p_earned bigint, p_available bigint, p_reserved bigint, p_spent bigint, p_reason text, p_actor uuid, p_event uuid, p_version uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE old_row rewards.point_transactions%ROWTYPE; result_id uuid;
BEGIN
 IF p_key IS NULL OR btrim(p_key) = '' THEN RAISE EXCEPTION 'Operation key required'; END IF;
 PERFORM 1 FROM rewards.wallets WHERE player_id=p_player FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found'; END IF;
 SELECT * INTO old_row FROM rewards.point_transactions WHERE operation_key=p_key;
 IF FOUND THEN
  IF ROW(old_row.player_id,old_row.delta_earned,old_row.delta_available,old_row.delta_reserved,old_row.delta_spent,old_row.reason,old_row.actor_id,old_row.event_id,old_row.rule_version_id)
   IS DISTINCT FROM ROW(p_player,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) THEN
   RAISE EXCEPTION 'Operation key conflict';
  END IF;
  RETURN old_row.id;
 END IF;
 INSERT INTO rewards.point_transactions(player_id,operation_key,delta_earned,delta_available,delta_reserved,delta_spent,reason,actor_id,event_id,rule_version_id)
 VALUES(p_player,p_key,p_earned,p_available,p_reserved,p_spent,p_reason,p_actor,p_event,p_version) RETURNING id INTO result_id;
 UPDATE rewards.wallets SET lifetime_earned=lifetime_earned+p_earned, available=available+p_available,
 reserved=reserved+p_reserved, spent=spent+p_spent, updated_at=now() WHERE player_id=p_player;
 RETURN result_id;
END; $function$;

CREATE OR REPLACE FUNCTION private.cm113_assert_owner()
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid:=auth.uid();
BEGIN
 IF actor IS NULL OR private.has_role(ARRAY['owner']) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
 PERFORM rewards.require_manager_permission(actor,'rules.manage');
 IF NOT EXISTS(SELECT 1 FROM rewards.auth_account_projection a WHERE a.id=actor AND a.deleted_at IS NULL AND a.email_confirmed_at IS NOT NULL AND (a.banned_until IS NULL OR a.banned_until<=clock_timestamp())) THEN
  RAISE EXCEPTION 'Active confirmed owner required' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $function$;

CREATE OR REPLACE FUNCTION private.cm113_manual_target(p_plato_id text)
 RETURNS TABLE(player_id uuid, link_id uuid, normalized_id text, display_name text, available bigint)
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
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
END $function$;

CREATE OR REPLACE FUNCTION private.cm113_manual_apply(p_token uuid, p_plato_id text, p_kind text, p_points bigint, p_event_date date, p_title text, p_note text, p_expected_player uuid, p_expected_link uuid, p_expected_available bigint)
 RETURNS TABLE(outcome text, applied bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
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
END $function$;

CREATE OR REPLACE FUNCTION public.rewards_cm113_manual_apply(p_token uuid, p_plato_id text, p_kind text, p_points bigint, p_event_date date, p_title text, p_note text, p_expected_player uuid, p_expected_link uuid, p_expected_available bigint)
 RETURNS TABLE(outcome text, applied bigint)
 LANGUAGE sql
 SET search_path TO 'pg_catalog'
AS $function$ SELECT * FROM private.cm113_manual_apply(p_token,p_plato_id,p_kind,p_points,p_event_date,p_title,p_note,p_expected_player,p_expected_link,p_expected_available); $function$;
\ir ../club-award-batch/candidate.sql
SELECT private.club_award_batch_prepare('20000000-0000-0000-0000-000000000001','2020-01-01','real contract success','[{"plato_id":"synthetic_one","points":10,"note":"one"},{"plato_id":"synthetic_two","points":5,"note":"two"}]');
DO $$ BEGIN IF EXISTS(SELECT 1 FROM rewards.point_transactions) OR (SELECT sum(available) FROM rewards.wallets)<>70 THEN RAISE EXCEPTION 'prepare posted points'; END IF; END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000091',false);
DO $$ BEGIN BEGIN PERFORM public.rewards_club_award_batch_list(); RAISE EXCEPTION 'expected denial'; EXCEPTION WHEN insufficient_privilege THEN NULL; END; END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000099',false);
DO $$
DECLARE b jsonb; s jsonb;
BEGIN
 b:=public.rewards_club_award_batch_list()->0;
 s:=public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true);
 IF s->>'status'<>'applied' OR (s->>'points')::int<>15 THEN RAISE EXCEPTION 'apply mismatch'; END IF;
 s:=public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true);
 IF s->>'status'<>'already_applied' THEN RAISE EXCEPTION 'replay mismatch'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>2 OR (SELECT sum(delta_earned) FROM rewards.point_transactions)<>15 OR (SELECT sum(available) FROM rewards.wallets)<>85 OR (SELECT count(*) FROM rewards.cm113_manual_receipts WHERE actor_id='00000000-0000-0000-0000-000000000099')<>2 OR (SELECT count(*) FROM rewards.cm113_event_details)<>2 OR (SELECT count(*) FROM rewards.audit_logs WHERE action='cm113.manual.apply')<>2 THEN RAISE EXCEPTION 'real CM113 receipt/ledger/audit mismatch'; END IF;
END $$;
SELECT private.club_award_batch_prepare('20000000-0000-0000-0000-000000000002','2020-01-01','real contract stale','[{"plato_id":"synthetic_one","points":5,"note":"one"},{"plato_id":"synthetic_two","points":5,"note":"two"}]');
-- Force a synthetic balance conflict for the second member.
UPDATE rewards.wallets SET available=available+1 WHERE player_id='00000000-0000-0000-0000-000000000002';
SET ROLE authenticated;
DO $$
DECLARE b jsonb;
BEGIN
 b:=public.rewards_club_award_batch_list()->0;
 BEGIN PERFORM public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',true); RAISE EXCEPTION 'expected stale denial'; EXCEPTION WHEN SQLSTATE '55000' THEN NULL; END;
 IF (public.rewards_club_award_batch_decide((b->>'id')::uuid,b->>'digest',false)->>'status')<>'rejected' THEN RAISE EXCEPTION 'reject failed'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.point_transactions)<>2 OR (SELECT count(*) FROM rewards.cm113_manual_receipts)<>2 OR (SELECT sum(available) FROM rewards.wallets)<>86 OR (SELECT count(*) FROM rewards.activity_events)<>2 THEN RAISE EXCEPTION 'real atomic rollback failed'; END IF;
END $$;
UPDATE rewards.manager_permissions SET revoked_at=clock_timestamp();
SET ROLE authenticated;
DO $$ BEGIN
 BEGIN PERFORM public.rewards_club_award_batch_list(); RAISE EXCEPTION 'expected revoked denial'; EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Permission denied' THEN RAISE; END IF; END;
END $$;
RESET ROLE;
SELECT 'PASS: actual CM113 functions with synthetic schema/JWT context (target, owner permission, ledger, receipts, audit, replay, stale atomic rollback, revocation)' AS result;
