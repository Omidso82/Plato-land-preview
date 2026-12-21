\set ON_ERROR_STOP on
-- Isolated representative schema and actual reviewed CM115 candidate SQL.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE p08_ir_service NOLOGIN NOBYPASSRLS;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE SCHEMA storage;
CREATE FUNCTION public.fi(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$SELECT ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid$$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
CREATE TABLE public.user_roles(user_id uuid,role text);
INSERT INTO public.user_roles VALUES(fi(90),'owner');
CREATE FUNCTION private.has_role(required_roles text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT EXISTS(SELECT 1 FROM public.user_roles WHERE user_id=auth.uid() AND role=ANY(required_roles))$$;
CREATE TABLE public.tournaments(id uuid primary key,status text,capacity integer,registration_open boolean,registration_ends_at timestamptz,starts_at timestamptz);
CREATE TABLE public.tournament_manager_access(tournament_id uuid,user_id uuid,granted_by uuid,permissions_configured boolean,primary key(tournament_id,user_id));
CREATE TABLE public.tournament_manager_section_permissions(tournament_id uuid,user_id uuid,permission_key text not null check(permission_key=any(array['registrations','groups','schedule','results']::text[])),granted_by uuid,primary key(tournament_id,user_id,permission_key));
CREATE FUNCTION private.can_manage_tournament_section(p_tournament_id uuid,p_permission_key text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT auth.uid() IS NOT NULL AND p_permission_key=any(array['registrations','groups','schedule','results']::text[]) AND (private.has_role(array['owner']) OR EXISTS(SELECT 1 FROM public.tournament_manager_access a WHERE a.tournament_id=p_tournament_id AND a.user_id=auth.uid() AND (NOT a.permissions_configured OR EXISTS(SELECT 1 FROM public.tournament_manager_section_permissions p WHERE p.tournament_id=a.tournament_id AND p.user_id=a.user_id AND p.permission_key=p_permission_key))))
$$;
CREATE TABLE private.p02_registration_config(tournament_id uuid primary key,rules jsonb,series_id uuid,external_series_id uuid,roster_locked_at timestamptz);
CREATE TABLE private.p03_group_stage(tournament_id uuid);
CREATE TABLE public.tournament_knockout_draws(tournament_id uuid);
CREATE TABLE public.profiles(id uuid,plato_id text);
CREATE TABLE public.registrations(id uuid primary key,tournament_id uuid,player_id uuid,plato_id text,status text,is_reserve boolean default false,reserve_position integer,slot_count integer default 1,created_at timestamptz default now(),registration_type text default 'individual');
CREATE TABLE public.registration_members(registration_id uuid,plato_id text);
CREATE TABLE public.registration_evidence(registration_id uuid references public.registrations(id) on delete cascade,storage_path text,submitted_by uuid);
CREATE TABLE storage.objects(name text,bucket_id text);
-- The unrelated P02 identity/suspension checks are represented by deterministic fixture stubs.
CREATE FUNCTION private.p02_lock_planned_series(uuid) RETURNS void LANGUAGE plpgsql AS $$BEGIN RETURN; END$$;
CREATE FUNCTION private.p02_check_eligible(uuid,text) RETURNS void LANGUAGE plpgsql AS $$BEGIN RETURN; END$$;
CREATE FUNCTION private.p02_validate_members(uuid,uuid) RETURNS void LANGUAGE plpgsql AS $$BEGIN RETURN; END$$;
CREATE FUNCTION private.p02_internal_eligible(uuid,text) RETURNS boolean LANGUAGE sql AS $$SELECT $2<>'BLOCKED'$$;
INSERT INTO public.tournaments VALUES(fi(1),'published',2,true,now()+interval '1 day',now()+interval '2 days'),(fi(2),'published',2,true,now()+interval '1 day',now()+interval '2 days'),(fi(3),'published',2,true,now()+interval '1 day',now()+interval '2 days'),(fi(4),'ongoing',2,false,now()-interval '1 day',now()-interval '1 day');
INSERT INTO private.p02_registration_config VALUES(fi(1),'{"capacity_unit":"players"}',fi(11),null,null),(fi(2),'{"capacity_unit":"players"}',fi(12),null,null);
INSERT INTO public.tournament_manager_access VALUES(fi(1),fi(91),fi(90),true),(fi(1),fi(94),fi(90),true),(fi(2),fi(92),fi(90),true),(fi(3),fi(91),fi(90),false),(fi(4),fi(91),fi(90),true);
INSERT INTO public.tournament_manager_section_permissions VALUES(fi(1),fi(91),'registrations',fi(90)),(fi(1),fi(94),'schedule',fi(90)),(fi(2),fi(92),'registrations',fi(90)),(fi(4),fi(91),'registrations',fi(90));
INSERT INTO public.registrations(id,tournament_id,player_id,plato_id,status,is_reserve,reserve_position) VALUES
(fi(100),fi(1),fi(200),'Alpha','approved',false,null),(fi(101),fi(1),fi(201),'Beta','pending',false,null),
(fi(102),fi(1),fi(202),'BLOCKED','pending',true,1),(fi(103),fi(1),fi(203),'Reserve-Exact','pending',true,2),(fi(104),fi(1),fi(204),'Gamma','pending',true,3),
(fi(110),fi(2),fi(210),'Other','approved',false,null),
(fi(120),fi(3),fi(220),'Legacy','approved',false,null),(fi(121),fi(3),fi(221),'LegacyReserve','pending',true,1),
(fi(130),fi(4),fi(230),'Started','approved',false,null);
GRANT USAGE ON SCHEMA public,private,auth,storage TO authenticated;
GRANT USAGE ON SCHEMA public,private TO p08_ir_service;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.tournament_manager_access,public.tournament_manager_section_permissions TO authenticated;
GRANT SELECT,UPDATE,DELETE ON public.registrations TO authenticated;
GRANT SELECT ON public.registration_evidence,public.tournaments TO authenticated;
GRANT SELECT ON public.registrations TO p08_ir_service;
ALTER TABLE public.registrations ENABLE ROW LEVEL SECURITY;
CREATE POLICY registration_auth_read ON public.registrations FOR SELECT TO authenticated USING(player_id=auth.uid() OR private.can_manage_tournament_section(tournament_id,'registrations'));
CREATE POLICY registration_auth_update ON public.registrations FOR UPDATE TO authenticated USING(private.can_manage_tournament_section(tournament_id,'registrations')) WITH CHECK(private.can_manage_tournament_section(tournament_id,'registrations'));
CREATE POLICY registrations_delete ON public.registrations FOR DELETE TO authenticated USING(player_id=auth.uid() OR private.can_manage_tournament_section(tournament_id,'registrations'));
CREATE POLICY fixture_service_limited ON public.registrations FOR SELECT TO p08_ir_service USING(private.can_manage_tournament_section(tournament_id,'registrations') OR (status in ('approved','registered') AND NOT is_reserve AND private.can_manage_tournament_section(tournament_id,'schedule')));
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
CREATE POLICY registration_evidence_delete_owner_or_admin ON storage.objects FOR DELETE TO authenticated USING(true);
ALTER TABLE public.tournament_manager_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tournament_manager_section_permissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_owner_access ON public.tournament_manager_access TO authenticated USING(private.has_role(array['owner'])) WITH CHECK(private.has_role(array['owner']));
CREATE POLICY fixture_owner_permissions ON public.tournament_manager_section_permissions TO authenticated USING(private.has_role(array['owner'])) WITH CHECK(private.has_role(array['owner']));
\ir ../../ops/universal-tournament/p08/CM115-REMOVAL-ACCESS-CANDIDATE.sql
\ir ../../ops/universal-tournament/p08/CM115-REGISTRATION-STATS-CANDIDATE.sql
CREATE TRIGGER p02_registration_guard BEFORE INSERT OR DELETE OR UPDATE ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.p02_registration_guard();
CREATE FUNCTION private.p02_withdrawal_promote_trigger() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$BEGIN
 IF new.status='withdrawn' AND old.status IN ('pending','approved','registered') AND NOT old.is_reserve AND EXISTS(SELECT 1 FROM private.p02_registration_config WHERE tournament_id=new.tournament_id) THEN
 PERFORM private.p02_fill_capacity_reserves(new.tournament_id); END IF; RETURN new; END$$;
CREATE TRIGGER p02_withdrawal_promote AFTER UPDATE OF status ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.p02_withdrawal_promote_trigger();
DO $$BEGIN
 IF has_function_privilege('authenticated','private.p02_record_withdrawal(uuid,uuid)','EXECUTE') OR has_function_privilege('p08_ir_service','private.p02_fill_capacity_reserves(uuid)','EXECUTE') OR has_function_privilege('anon','public.cm115_registration_counts(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Expanded direct privileges'; END IF;
END$$;
SET ROLE p08_ir_service;
SELECT set_config('request.jwt.claim.sub',fi(94)::text,false);
DO $$DECLARE s record;BEGIN
 IF (SELECT count(*) FROM public.registrations WHERE tournament_id=fi(1))<>1 THEN RAISE EXCEPTION 'Fixture must hide pending and reserves under RLS'; END IF;
 SELECT * INTO STRICT s FROM private.cm115_registration_stats(fi(1));
 IF s.occupied<>2 OR s.reserves<>3 OR s.capacity<>2 OR s."canEdit" OR s."canWithdraw" THEN RAISE EXCEPTION 'Aggregate or flags incorrect'; END IF;
 BEGIN PERFORM private.cm115_registration_stats(fi(2)); RAISE EXCEPTION 'Cross-tournament counts'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$BEGIN
 IF private.cm115_can_remove_registration(fi(1)) OR private.cm115_can_remove_registration(fi(3)) THEN RAISE EXCEPTION 'Existing or legacy default granted removal'; END IF;
 BEGIN PERFORM private.p02_record_withdrawal(fi(1),fi(100)); RAISE EXCEPTION 'Unauthorized withdrawal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$BEGIN
 BEGIN PERFORM public.remove_tournament_registration(fi(120)); RAISE EXCEPTION 'Legacy removal without independent grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 DELETE FROM public.registrations WHERE id=fi(120);
 IF NOT FOUND THEN NULL; ELSE RAISE EXCEPTION 'Direct legacy delete bypass'; END IF;
 BEGIN UPDATE public.registrations SET status='withdrawn' WHERE id=fi(120); RAISE EXCEPTION 'Direct legacy withdrawal bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.save_tournament_manager_access(fi(1),'[]'::jsonb); RAISE EXCEPTION 'Manager granted self access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
SELECT set_config('request.jwt.claim.sub',fi(90)::text,false);
SELECT public.save_tournament_manager_access(fi(1),jsonb_build_array(jsonb_build_object('user_id',fi(91),'permissions',jsonb_build_array('registrations','registration_remove')),jsonb_build_object('user_id',fi(94),'permissions',jsonb_build_array('schedule'))));
SELECT public.save_tournament_manager_access(fi(3),jsonb_build_array(jsonb_build_object('user_id',fi(91),'permissions',jsonb_build_array('registrations','registration_remove'))));
SELECT public.save_tournament_manager_access(fi(4),jsonb_build_array(jsonb_build_object('user_id',fi(91),'permissions',jsonb_build_array('registrations','registration_remove'))));
RESET ROLE;
SET ROLE p08_ir_service;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$DECLARE s record;BEGIN
 SELECT * INTO STRICT s FROM private.cm115_registration_stats(fi(1));
 IF NOT s."canWithdraw" OR s."canEdit" THEN RAISE EXCEPTION 'Delegated capability flags'; END IF;
 BEGIN PERFORM private.p02_record_withdrawal(fi(2),fi(110)); RAISE EXCEPTION 'Cross-tournament removal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM private.p02_record_withdrawal(fi(1),fi(110)); RAISE EXCEPTION 'Foreign registration removal'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 PERFORM private.p02_record_withdrawal(fi(1),fi(100));
 BEGIN PERFORM private.p02_record_withdrawal(fi(1),fi(100)); RAISE EXCEPTION 'Duplicate removal'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END$$;
RESET ROLE;
DO $$BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(100) AND status='withdrawn') OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(102) AND is_reserve) OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(103) AND NOT is_reserve AND status='pending' AND reserve_position IS NULL) OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(104) AND is_reserve) THEN RAISE EXCEPTION 'Managed removal did not preserve row or promote eligible reserve'; END IF;
END$$;
UPDATE private.p02_registration_config SET roster_locked_at=now() WHERE tournament_id=fi(1);
SET ROLE p08_ir_service;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$BEGIN
 BEGIN PERFORM private.p02_record_withdrawal(fi(1),fi(101)); RAISE EXCEPTION 'Locked-roster removal'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END$$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$BEGIN
 BEGIN PERFORM public.remove_tournament_registration(fi(130)); RAISE EXCEPTION 'Started legacy removal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.remove_tournament_registration(fi(120));
END$$;
RESET ROLE;
DO $$BEGIN
 IF EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(120)) OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE id=fi(121) AND NOT is_reserve) THEN RAISE EXCEPTION 'Legacy reserve promotion failed'; END IF;
END$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',fi(90)::text,false);
SELECT public.save_tournament_manager_access(fi(1),jsonb_build_array(jsonb_build_object('user_id',fi(91),'permissions',jsonb_build_array('registrations')),jsonb_build_object('user_id',fi(94),'permissions',jsonb_build_array('schedule'))));
RESET ROLE;
SET ROLE p08_ir_service;
SELECT set_config('request.jwt.claim.sub',fi(91)::text,false);
DO $$BEGIN IF private.cm115_can_remove_registration(fi(1)) THEN RAISE EXCEPTION 'Revoked removal still granted'; END IF; END$$;
RESET ROLE;
SELECT 'CM115 scope, RLS-independent counts, exact grant/revocation, managed history and reserve promotion, cross-tournament and legacy restrictions PASS' AS result;
