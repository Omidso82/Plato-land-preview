-- Synthetic lifecycle/RLS/RPC test harness. Runs only in the PostgreSQL 17 CI service.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS storage;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
CREATE TABLE public.user_roles(user_id uuid NOT NULL,role text NOT NULL);
CREATE TABLE public.tournaments(
 id uuid PRIMARY KEY,title text NOT NULL,game_type text NOT NULL,series_name text,description text,rules text,
 status text NOT NULL,registration_open boolean NOT NULL DEFAULT false,capacity integer,prize_details jsonb,
 starts_at timestamptz,completed_at timestamptz,registration_starts_at timestamptz,registration_ends_at timestamptz,
 created_by uuid,updated_at timestamptz,platform_settings jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE public.profiles(id uuid PRIMARY KEY,display_name text NOT NULL,plato_id text NOT NULL);
CREATE TABLE public.player_bans(normalized_plato_id text,active boolean,starts_at timestamptz,ends_at timestamptz,tournament_id uuid);
CREATE TABLE public.registration_members(tournament_id uuid NOT NULL,registration_id uuid NOT NULL,display_name text NOT NULL,plato_id text NOT NULL,is_captain boolean NOT NULL DEFAULT false);
CREATE TABLE public.registrations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),tournament_id uuid NOT NULL,player_id uuid NOT NULL,status text NOT NULL,
 rules_accepted_at timestamptz,evidence_path text,registration_type text NOT NULL DEFAULT 'individual',
 is_reserve boolean NOT NULL DEFAULT false,display_name text,plato_id text,team_name text,reserve_position bigint,
 slot_count integer NOT NULL DEFAULT 1,created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(tournament_id,player_id)
);
CREATE TABLE public.registration_evidence(
 registration_id uuid NOT NULL,submitted_by uuid NOT NULL,storage_path text NOT NULL,rules_accepted_at timestamptz NOT NULL,
 extracted_data jsonb NOT NULL,extraction_status text NOT NULL
);
CREATE TABLE storage.objects(bucket_id text NOT NULL,name text NOT NULL,PRIMARY KEY(bucket_id,name));
CREATE OR REPLACE FUNCTION storage.foldername(p_name text) RETURNS text[] LANGUAGE sql IMMUTABLE
AS $$ SELECT (string_to_array(p_name,'/'))[1:greatest(array_length(string_to_array(p_name,'/'),1)-1,0)] $$;
CREATE OR REPLACE FUNCTION private.has_role(p_roles text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT EXISTS(SELECT 1 FROM public.user_roles r WHERE r.user_id=auth.uid() AND r.role=ANY(p_roles)) $$;
CREATE OR REPLACE FUNCTION private.can_manage_tournament_section(p_id uuid,p_section text) RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $$ SELECT private.has_role(ARRAY['owner','مالک کل']) $$;
CREATE OR REPLACE FUNCTION private.is_banned(p_id text,p_tournament_id uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $$ SELECT EXISTS(SELECT 1 FROM public.player_bans b WHERE b.normalized_plato_id=lower(btrim(p_id)) AND b.active AND (b.tournament_id IS NULL OR b.tournament_id=p_tournament_id)) $$;
CREATE OR REPLACE FUNCTION private.is_tournament_public(p_tournament_id uuid) RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT true $$;
CREATE OR REPLACE FUNCTION private.assign_registration_reserve() RETURNS trigger LANGUAGE plpgsql
AS $$ BEGIN RAISE EXCEPTION 'baseline registration trigger'; END $$;
CREATE TRIGGER registrations_assign_reserve BEFORE INSERT ON public.registrations
FOR EACH ROW EXECUTE FUNCTION private.assign_registration_reserve();
CREATE FUNCTION public.submit_tournament_registration(
 p_tournament_id uuid,p_evidence_path text,p_extracted_data jsonb,p_display_name text,p_plato_id text,p_rules_text text,
 p_registration_type text DEFAULT 'individual',p_team_name text DEFAULT NULL,p_members jsonb DEFAULT '[]'::jsonb
) RETURNS uuid LANGUAGE plpgsql SET search_path=''
AS $$ BEGIN RAISE EXCEPTION 'baseline registration RPC' USING ERRCODE='P0001'; END $$;
CREATE FUNCTION public.submit_tournament_registration(p_tournament_id uuid,p_evidence_path text,p_extracted_data jsonb)
RETURNS uuid LANGUAGE plpgsql SET search_path=''
AS $$
DECLARE v_user uuid:=auth.uid(); v_id uuid; v_accepted timestamptz:=now();
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF p_evidence_path IS NULL OR p_evidence_path !~ ('^'||v_user::text||'/'||p_tournament_id::text||'/[^/]+$') THEN RAISE EXCEPTION 'Invalid evidence path'; END IF;
 IF jsonb_typeof(p_extracted_data)<>'object' THEN RAISE EXCEPTION 'Registration evidence must be a JSON object'; END IF;
 INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,evidence_path,registration_type)
 VALUES(p_tournament_id,v_user,'pending',v_accepted,p_evidence_path,'individual') RETURNING id INTO v_id;
 INSERT INTO public.registration_evidence(registration_id,submitted_by,storage_path,rules_accepted_at,extracted_data,extraction_status)
 VALUES(v_id,v_user,p_evidence_path,v_accepted,p_extracted_data,'pending_review');
 RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.submit_tournament_registration(uuid,text,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_tournament_registration(uuid,text,jsonb) TO authenticated;
GRANT USAGE ON SCHEMA public,auth,private,storage TO anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated,service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.user_roles,public.profiles,public.player_bans,public.registration_members,public.registrations,public.registration_evidence,public.tournaments,storage.objects TO authenticated;
GRANT SELECT ON public.tournaments,public.registrations TO anon;
ALTER TABLE public.tournaments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.registrations ENABLE ROW LEVEL SECURITY;
CREATE POLICY tournaments_public ON public.tournaments FOR SELECT TO anon,authenticated
 USING(status IN ('published','ongoing','completed','cancelled') AND private.is_tournament_public(id));
CREATE POLICY tournaments_owner_update ON public.tournaments FOR UPDATE TO authenticated
 USING(private.has_role(ARRAY['owner','مالک کل'])) WITH CHECK(private.has_role(ARRAY['owner','مالک کل']));
CREATE POLICY registrations_public ON public.registrations FOR SELECT TO anon
 USING(status IN ('approved','registered') AND NOT is_reserve AND private.is_tournament_public(tournament_id));
CREATE POLICY registrations_insert ON public.registrations FOR INSERT TO authenticated
 WITH CHECK(player_id=auth.uid() AND rules_accepted_at IS NOT NULL
 AND (evidence_path IS NULL OR ((storage.foldername(evidence_path))[1]=auth.uid()::text AND EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='registration-evidence' AND o.name=registrations.evidence_path)))
 AND EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=auth.uid() AND NOT private.is_banned(p.plato_id,registrations.tournament_id))
 AND EXISTS(SELECT 1 FROM public.tournaments t WHERE t.id=registrations.tournament_id AND t.status='published' AND t.registration_open
  AND (t.registration_starts_at IS NULL OR t.registration_starts_at<=now())
  AND (t.registration_ends_at IS NULL OR t.registration_ends_at>now())
  AND ((registrations.evidence_path IS NOT NULL) OR COALESCE((t.platform_settings->>'require_profile_screenshot')::boolean,true)=false)));
INSERT INTO public.user_roles VALUES
 ('10000000-0000-4000-8000-000000000001','owner'),
 ('10000000-0000-4000-8000-000000000002','player'),
 ('10000000-0000-4000-8000-000000000003','player'),
 ('10000000-0000-4000-8000-000000000004','player'),
 ('10000000-0000-4000-8000-000000000005','player');
INSERT INTO public.profiles VALUES
 ('10000000-0000-4000-8000-000000000001','Owner','OWNER1'),
 ('10000000-0000-4000-8000-000000000002','Player 1','P1'),
 ('10000000-0000-4000-8000-000000000003','Player 2','P2'),
 ('10000000-0000-4000-8000-000000000004','Player 3','P3'),
 ('10000000-0000-4000-8000-000000000005','Player 4','P4');
INSERT INTO public.tournaments(id,title,game_type,series_name,rules,status,registration_open,capacity,registration_starts_at,registration_ends_at,starts_at,platform_settings)
VALUES
 ('30000000-0000-4000-8000-000000000001','سری اول حذفی منچ انفرادی','منچ','سری اول','', 'published',true,NULL,now()+interval '1 hour',NULL,now()+interval '6 days','{"participation":"individual","capacity_unit":"players","require_profile_screenshot":false,"reserve_enabled":false}'),
 ('30000000-0000-4000-8000-000000000002','فوتبال معوق','فوتبال','فصل نامشخص','', 'draft',false,NULL,NULL,NULL,NULL,'{"participation":"individual","capacity_unit":"players"}'),
 ('30000000-0000-4000-8000-000000000003','سری اول تخته‌نرد','تخته نرد','سری اول','', 'published',false,NULL,NULL,NULL,NULL,'{}'),
 ('30000000-0000-4000-8000-000000000004','ظرفیت محدود','منچ','سری آزمایشی','', 'published',true,1,now()-interval '1 hour',NULL,now()+interval '6 days','{"participation":"individual","capacity_unit":"players","require_profile_screenshot":false,"reserve_enabled":false}'),
 ('30000000-0000-4000-8000-000000000005','ظرفیت محدود مستقیم','منچ','سری آزمایشی','', 'published',true,1,now()-interval '1 hour',NULL,now()+interval '6 days','{"participation":"individual","capacity_unit":"players","require_profile_screenshot":false,"reserve_enabled":false}');
BEGIN;
ALTER TABLE public.registrations DISABLE TRIGGER registrations_assign_reserve;
INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id)
VALUES('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','approved',now(),'individual','Player 1','P1');
ALTER TABLE public.registrations ENABLE TRIGGER registrations_assign_reserve;
\i supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql
DO $$
BEGIN
 IF has_function_privilege('anon','public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'anon unexpectedly can execute new registration RPC'; END IF;
 IF NOT has_function_privilege('authenticated','public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'authenticated execute grant missing'; END IF;
 IF has_function_privilege('authenticated','public.submit_tournament_registration(uuid,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'legacy overload remains executable'; END IF;
END $$;
SET ROLE anon;
DO $$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM public.tournaments WHERE id='30000000-0000-4000-8000-000000000001';
 IF n<>1 THEN RAISE EXCEPTION 'published first-edition non-backgammon tournament is not public before registration'; END IF;
 SELECT count(*) INTO n FROM public.tournaments WHERE id='30000000-0000-4000-8000-000000000003';
 IF n<>0 THEN RAISE EXCEPTION 'legacy first-edition backgammon archive became public'; END IF;
 SELECT count(*) INTO n FROM public.tournaments WHERE id='30000000-0000-4000-8000-000000000002';
 IF n<>0 THEN RAISE EXCEPTION 'postponed draft football was exposed'; END IF;
 SELECT count(*) INTO n FROM public.registrations WHERE tournament_id='30000000-0000-4000-8000-000000000002';
 IF n<>0 THEN RAISE EXCEPTION 'approved registration from unpublished tournament was exposed'; END IF;
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Guest','GUEST',''); RAISE EXCEPTION 'guest registration unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
DO $$
BEGIN
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 1','P1','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'registration before start unexpectedly succeeded';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002/30000000-0000-4000-8000-000000000001/test.jpg','{}'::jsonb); RAISE EXCEPTION 'legacy overload unexpectedly executable';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

UPDATE public.tournaments SET registration_starts_at=now()-interval '1 minute' WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $$
BEGIN
 BEGIN
  INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id)
  VALUES('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000003','pending',now(),'individual','Player 2','P1');
  RAISE EXCEPTION 'direct insert with mismatched profile Plato ID unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
SELECT private.plato_land_registration_plato_id_available('30000000-0000-4000-8000-000000000001','P1') AS identity_allowed,
       (auth.uid()='10000000-0000-4000-8000-000000000002') AS actor_ok,
       EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=auth.uid() AND lower(btrim(p.plato_id))=lower(btrim('P1'))) AS profile_ok,
       EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=auth.uid() AND NOT private.is_banned(p.plato_id,'30000000-0000-4000-8000-000000000001')) AS ban_ok,
       EXISTS(SELECT 1 FROM public.tournaments t WHERE t.id='30000000-0000-4000-8000-000000000001' AND t.status='published' AND t.registration_open AND (t.registration_starts_at IS NULL OR t.registration_starts_at<=now()) AND (t.registration_ends_at IS NULL OR t.registration_ends_at>now()) AND coalesce((t.platform_settings->>'require_profile_screenshot')::boolean,true)=false) AS schedule_ok;
SAVEPOINT registration_rls_control;
INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id)
VALUES('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','pending',now(),'individual','Player 1','P1');
ROLLBACK TO SAVEPOINT registration_rls_control;
SELECT public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 1','P1','','individual',NULL,'[]'::jsonb);
DO $$
BEGIN
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 1','P1','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'duplicate player unexpectedly succeeded';
 EXCEPTION WHEN unique_violation THEN NULL; END;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
SELECT public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 2','P2','','individual',NULL,'[]'::jsonb);
RESET ROLE;
DO $$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM public.registrations WHERE tournament_id='30000000-0000-4000-8000-000000000001' AND NOT is_reserve;
 IF n<>2 THEN RAISE EXCEPTION 'unlimited capacity rejected a second distinct synthetic player'; END IF;
END $$;
UPDATE public.tournaments SET registration_ends_at=now()-interval '1 minute' WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $$
BEGIN
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 2','P2','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'registration after end unexpectedly succeeded';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
END $$;
RESET ROLE;
UPDATE public.tournaments SET registration_ends_at=NULL,registration_open=false WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $$
BEGIN
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000001',NULL,'{}'::jsonb,'Player 2','P2','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'manual close ignored';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 UPDATE public.tournaments SET registration_open=true WHERE id='30000000-0000-4000-8000-000000000001';
 IF FOUND THEN RAISE EXCEPTION 'ordinary user changed registration permission'; END IF;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
UPDATE public.tournaments SET registration_open=true WHERE id='30000000-0000-4000-8000-000000000001';
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $$
BEGIN
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000002',NULL,'{}'::jsonb,'Player 2','P2','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'postponed football unexpectedly registered';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
END $$;
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',true);
SELECT public.submit_tournament_registration('30000000-0000-4000-8000-000000000004',NULL,'{}'::jsonb,'Player 4','P4','','individual',NULL,'[]'::jsonb);
DO $$
BEGIN
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
 BEGIN PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000004',NULL,'{}'::jsonb,'Player 2','P2','','individual',NULL,'[]'::jsonb); RAISE EXCEPTION 'limited-capacity overflow unexpectedly succeeded';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
END $$;
DO $r01$
DECLARE n integer;
BEGIN
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000005',true);
 INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id,slot_count)
 VALUES('30000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000005','pending',now(),'individual','Player 4','P4',-9);
 SELECT slot_count INTO n FROM public.registrations WHERE tournament_id='30000000-0000-4000-8000-000000000005';
 IF n<>1 THEN RAISE EXCEPTION 'direct INSERT negative slot_count was not normalized to one'; END IF;
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',true);
 BEGIN
  INSERT INTO public.registrations(tournament_id,player_id,status,rules_accepted_at,registration_type,display_name,plato_id,slot_count)
  VALUES('30000000-0000-4000-8000-000000000005','10000000-0000-4000-8000-000000000004','pending',now(),'individual','Player 3','P3',1);
  RAISE EXCEPTION 'direct INSERT exceeded limited capacity';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
END $r01$;
RESET ROLE;

-- Football S1 uses scheduled, uncapped individual registration with no evidence.
INSERT INTO public.tournaments(id,title,game_type,series_name,rules,status,registration_open,capacity,registration_starts_at,registration_ends_at,starts_at,platform_settings)
VALUES ('30000000-0000-4000-8000-000000000006','Football R01 fixture','فوتبال','سری اول','Synthetic rules','published',true,NULL,
 now()+interval '1 hour',now()+interval '4 days',now()+interval '7 days',
 '{"lifecycle_status":"بسته","participation":"individual","progression":"groups_knockout","require_profile_screenshot":false,"reserve_enabled":false}');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
DO $football_before$
BEGIN
 BEGIN
  PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000006',NULL,'{}','Player 2','P2','Synthetic rules','individual',NULL,'[]');
  RAISE EXCEPTION 'scheduled football registration opened early';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
 END;
END $football_before$;
RESET ROLE;

UPDATE public.tournaments SET registration_starts_at=now() WHERE id='30000000-0000-4000-8000-000000000006';
SET ROLE authenticated;
SELECT set_config('test.football_registration_id',
 public.submit_tournament_registration('30000000-0000-4000-8000-000000000006',NULL,'{}','Player 2','P2','Synthetic rules','individual',NULL,'[]')::text,true);
RESET ROLE;
DO $football_open$
DECLARE registration_id uuid := current_setting('test.football_registration_id')::uuid;
BEGIN
 IF NOT EXISTS (
  SELECT 1 FROM public.registrations r WHERE r.id=registration_id
   AND r.tournament_id='30000000-0000-4000-8000-000000000006'
   AND r.player_id='10000000-0000-4000-8000-000000000003' AND r.status='pending'
   AND r.registration_type='individual' AND r.slot_count=1 AND NOT r.is_reserve AND r.evidence_path IS NULL
 ) THEN RAISE EXCEPTION 'football registration did not create an individual pending entry'; END IF;
END $football_open$;

UPDATE public.tournaments SET registration_starts_at=now()-interval '4 days',registration_ends_at=now() WHERE id='30000000-0000-4000-8000-000000000006';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',true);
DO $football_closed$
BEGIN
 BEGIN
  PERFORM public.submit_tournament_registration('30000000-0000-4000-8000-000000000006',NULL,'{}','Player 3','P3','Synthetic rules','individual',NULL,'[]');
  RAISE EXCEPTION 'football registration accepted a request at the end boundary';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
 END;
END $football_closed$;
RESET ROLE;

ROLLBACK;
DO $$
BEGIN
 IF position('baseline registration RPC' in pg_get_functiondef('public.submit_tournament_registration(uuid,text,jsonb,text,text,text,text,text,jsonb)'::regprocedure))=0 THEN RAISE EXCEPTION 'RPC migration rollback failed'; END IF;
 IF position('baseline registration trigger' in pg_get_functiondef('private.assign_registration_reserve()'::regprocedure))=0 THEN RAISE EXCEPTION 'trigger migration rollback failed'; END IF;
 IF position('SELECT true' in pg_get_functiondef('private.is_tournament_public(uuid)'::regprocedure))=0 THEN RAISE EXCEPTION 'public visibility migration rollback failed'; END IF;
 IF to_regprocedure('private.plato_land_registration_plato_id_available(uuid,text)') IS NOT NULL THEN RAISE EXCEPTION 'registration identity helper migration rollback failed'; END IF;
 IF EXISTS(SELECT 1 FROM public.registrations) THEN RAISE EXCEPTION 'test rows survived transaction rollback'; END IF;
END $$;
SELECT 'R01 isolated lifecycle, visibility, time, permissions, capacity, duplicate, legacy overload, and rollback tests passed' AS result;
