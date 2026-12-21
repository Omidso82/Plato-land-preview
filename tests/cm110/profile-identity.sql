\set ON_ERROR_STOP on
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;
CREATE SCHEMA rewards; CREATE SCHEMA rewards_private;
CREATE TABLE public.profiles(id uuid PRIMARY KEY,plato_id text NOT NULL UNIQUE);
CREATE TABLE rewards.players(id uuid DEFAULT gen_random_uuid() PRIMARY KEY,auth_user_id uuid UNIQUE,status text NOT NULL);
CREATE TABLE rewards.auth_account_projection(id uuid PRIMARY KEY,created_at timestamptz NOT NULL,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz);
CREATE TABLE rewards.identity_links(id uuid DEFAULT gen_random_uuid() PRIMARY KEY,player_id uuid NOT NULL REFERENCES rewards.players,auth_user_id uuid NOT NULL,plato_id text NOT NULL,normalized_id text GENERATED ALWAYS AS (lower(btrim(plato_id))) STORED,valid_from timestamptz NOT NULL,valid_until timestamptz,verified_at timestamptz NOT NULL,CHECK(valid_until IS NULL OR valid_until>valid_from));
CREATE UNIQUE INDEX identity_active_account ON rewards.identity_links(auth_user_id) WHERE valid_until IS NULL;
CREATE UNIQUE INDEX identity_active_plato ON rewards.identity_links(normalized_id) WHERE valid_until IS NULL;
CREATE UNIQUE INDEX identity_active_player ON rewards.identity_links(player_id) WHERE valid_until IS NULL;
CREATE TABLE rewards.audit_logs(id uuid DEFAULT gen_random_uuid(),actor_id uuid,action text,entity_type text,entity_id uuid,reason text,details jsonb);
CREATE TABLE rewards.reward_requests(id uuid DEFAULT gen_random_uuid(),player_id uuid,status text);
ALTER TABLE rewards.reward_requests ENABLE ROW LEVEL SECURITY;
CREATE TABLE rewards.daily_identity_claims(normalized_id text,activity_date date,player_id uuid,PRIMARY KEY(normalized_id,activity_date));
CREATE TABLE rewards.activity_events(id uuid DEFAULT gen_random_uuid(),player_id uuid,event_type text,event_key text,activity_date date,source_ref text,status text,UNIQUE(player_id,event_type,activity_date));
CREATE FUNCTION public.rewards_request_identity_verification(text) RETURNS text LANGUAGE sql AS $$ SELECT 'legacy'::text $$;
CREATE FUNCTION public.rewards_verify_identity(uuid,text,text) RETURNS text LANGUAGE sql AS $$ SELECT 'legacy'::text $$;
GRANT EXECUTE ON FUNCTION public.rewards_request_identity_verification(text), public.rewards_verify_identity(uuid,text,text) TO authenticated;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.auth_account_projection ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.identity_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE rewards.audit_logs ENABLE ROW LEVEL SECURITY;
GRANT SELECT,INSERT,UPDATE ON public.profiles TO authenticated;
CREATE POLICY own_profile ON public.profiles TO authenticated USING(id=NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid) WITH CHECK(id=NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid);
INSERT INTO rewards.auth_account_projection(id,created_at,email_confirmed_at)
SELECT ('00000000-0000-4000-8000-00000000000'||x)::uuid,clock_timestamp()-interval '10 days',clock_timestamp()-interval '10 days' FROM generate_series(1,5) x;
INSERT INTO rewards.players(auth_user_id,status) SELECT id,'active' FROM rewards.auth_account_projection WHERE id::text NOT LIKE '%4';
INSERT INTO public.profiles VALUES
('00000000-0000-4000-8000-000000000001','Alpha'),
('00000000-0000-4000-8000-000000000002','@Beta'),
('00000000-0000-4000-8000-000000000004','Delta');
-- Existing independently verified and consistent link; must retain its original interval.
INSERT INTO rewards.identity_links(player_id,auth_user_id,plato_id,valid_from,verified_at)
SELECT id,auth_user_id,'Alpha',clock_timestamp()-interval '5 days',clock_timestamp()-interval '5 days' FROM rewards.players WHERE auth_user_id='00000000-0000-4000-8000-000000000001';
\ir ../../supabase/migrations/20261221043000_rewards_profile_identity.sql
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.identity_links WHERE valid_until IS NULL)<>2 THEN RAISE EXCEPTION 'active backfill count'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.identity_links WHERE normalized_id='beta' AND plato_id='Beta' AND valid_from>clock_timestamp()-interval '1 minute') THEN RAISE EXCEPTION 'normalized non-backdated beta link missing'; END IF;
 IF NOT EXISTS(SELECT 1 FROM rewards.identity_links WHERE normalized_id='alpha' AND valid_from<clock_timestamp()-interval '4 days') THEN RAISE EXCEPTION 'legacy interval overwritten'; END IF;
 IF has_function_privilege('authenticated','public.rewards_request_identity_verification(text)','execute') OR has_function_privilege('authenticated','public.rewards_verify_identity(uuid,text,text)','execute') OR has_function_privilege('authenticated','rewards_private.sync_profile_identity(uuid)','execute') OR has_function_privilege('service_role','rewards_private.sync_profile_identity(uuid)','execute') OR has_function_privilege('anon','rewards_private.sync_profile_identity_trigger()','execute') THEN RAISE EXCEPTION 'legacy or private ACL'; END IF;
END $$;
CREATE OR REPLACE FUNCTION rewards.ingest_daily_candidate(p_id text, p_day date, p_source text)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE a timestamptz; b timestamptz; p uuid; n integer;
BEGIN
IF p_day IS NULL OR p_id IS NULL OR btrim(p_id)='' OR p_source IS NULL OR btrim(p_source)='' THEN RAISE EXCEPTION 'Invalid input'; END IF;
a:=p_day::timestamp AT TIME ZONE 'Asia/Tehran'; b:=(p_day+1)::timestamp AT TIME ZONE 'Asia/Tehran';
IF b>now() THEN RETURN 'review'; END IF;
LOCK TABLE rewards.identity_links IN SHARE MODE;
SELECT count(*) INTO n FROM rewards.identity_links l WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<b AND (l.valid_until IS NULL OR l.valid_until>a);
IF n<>1 THEN RETURN 'review'; END IF;
SELECT l.player_id INTO p FROM rewards.identity_links l JOIN rewards.auth_account_projection u ON u.id=l.auth_user_id AND (u.banned_until IS NULL OR u.banned_until<=clock_timestamp()) JOIN rewards.players m ON m.id=l.player_id WHERE l.normalized_id=lower(btrim(p_id)) AND l.valid_from<=a AND (l.valid_until IS NULL OR l.valid_until>=b) AND l.verified_at<=a AND u.created_at<=a AND m.status='active';
IF NOT FOUND THEN RETURN 'review'; END IF;
PERFORM rewards.claim_daily_identity(p_id,p_day,p);
INSERT INTO rewards.activity_events(player_id,event_type,event_key,activity_date,source_ref,status) VALUES(p,'daily_activity',p_day::text,p_day,p_source,'eligible') ON CONFLICT DO NOTHING;
IF FOUND THEN RETURN 'eligible'; ELSE RETURN 'duplicate'; END IF;
END; $function$;

CREATE OR REPLACE FUNCTION rewards.claim_daily_identity(p_id text, p_day date, p_player uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
BEGIN
INSERT INTO rewards.daily_identity_claims VALUES(lower(btrim(p_id)),p_day,p_player) ON CONFLICT DO NOTHING;
PERFORM 1 FROM rewards.daily_identity_claims WHERE normalized_id=lower(btrim(p_id)) AND activity_date=p_day AND player_id=p_player FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Conflicting daily owner'; END IF;
END; $function$;

DO $$ DECLARE d date:=(clock_timestamp() AT TIME ZONE 'Asia/Tehran')::date-1; BEGIN
 IF rewards.ingest_daily_candidate('alpha',d,'synthetic')<>'eligible' OR rewards.ingest_daily_candidate('alpha',d,'synthetic')<>'duplicate' THEN RAISE EXCEPTION 'historical full-day or dedup regression'; END IF;
 IF rewards.ingest_daily_candidate('beta',d,'synthetic')<>'review' THEN RAISE EXCEPTION 'backdated credit'; END IF;
END $$;
-- Valid new link via membership creation after profile, and profile creation after membership.
INSERT INTO rewards.players(auth_user_id,status) VALUES('00000000-0000-4000-8000-000000000004','active');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
INSERT INTO public.profiles VALUES('00000000-0000-4000-8000-000000000003','Gamma');
DO $$ BEGIN
 BEGIN UPDATE public.profiles SET plato_id='@ALPHA' WHERE id='00000000-0000-4000-8000-000000000003'; RAISE EXCEPTION 'duplicate profile accepted'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN UPDATE public.profiles SET plato_id='bad id' WHERE id='00000000-0000-4000-8000-000000000003'; RAISE EXCEPTION 'bad id accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET ROLE;
INSERT INTO rewards.reward_requests(player_id,status) SELECT id,'pending' FROM rewards.players WHERE auth_user_id='00000000-0000-4000-8000-000000000003';
SET ROLE authenticated;
DO $$ BEGIN
 BEGIN UPDATE public.profiles SET plato_id='GammaNew' WHERE id='00000000-0000-4000-8000-000000000003'; RAISE EXCEPTION 'open reward redirected'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET ROLE;
UPDATE rewards.reward_requests SET status='cancelled';
SET ROLE authenticated;
UPDATE public.profiles SET plato_id='GammaNew' WHERE id='00000000-0000-4000-8000-000000000003';
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000005',false);
DO $$ BEGIN
 BEGIN INSERT INTO public.profiles VALUES('00000000-0000-4000-8000-000000000005','gAmMa'); RAISE EXCEPTION 'historically owned ID stolen'; EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
INSERT INTO public.profiles VALUES('00000000-0000-4000-8000-000000000005','Epsilon');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub','',false);
DO $$ BEGIN
 IF (SELECT count(*) FROM rewards.identity_links WHERE valid_until IS NULL)<>5 THEN RAISE EXCEPTION 'sync active count'; END IF;
 IF (SELECT count(*) FROM rewards.identity_links WHERE normalized_id='gamma' AND valid_until IS NOT NULL)<>1 OR NOT EXISTS(SELECT 1 FROM rewards.identity_links WHERE normalized_id='gammanew' AND valid_until IS NULL) THEN RAISE EXCEPTION 'missing change history'; END IF;
 IF (SELECT count(*) FROM rewards.activity_events)<>1 THEN RAISE EXCEPTION 'unexpected activity'; END IF;
 IF (SELECT count(*) FROM rewards.audit_logs WHERE action='profile_identity.link')<>5 OR (SELECT count(*) FROM rewards.audit_logs WHERE action='profile_identity.close')<>1 THEN RAISE EXCEPTION 'audit missing or duplicate'; END IF;
END $$;
UPDATE rewards.players SET status='suspended' WHERE auth_user_id='00000000-0000-4000-8000-000000000003';
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM rewards.identity_links WHERE auth_user_id='00000000-0000-4000-8000-000000000003' AND valid_until IS NULL) THEN RAISE EXCEPTION 'suspended link remained'; END IF;
END $$;
SELECT 'CM110 isolated profile identity regression passed' AS result;
