\set ON_ERROR_STOP on
DO $$BEGIN
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='p08_ir_service') THEN CREATE ROLE p08_ir_service NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END$$;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE RETURN nullif(current_setting('request.jwt.claim.sub',true),'')::uuid;
CREATE FUNCTION private.p08_runtime_uid() RETURNS uuid LANGUAGE sql STABLE RETURN auth.uid();
CREATE FUNCTION private.can_manage_tournament_section(p_tournament_id uuid,p_permission_key text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER RETURN private.p08_runtime_uid()='00000000-0000-4000-8000-000000000001'::uuid AND p_tournament_id='00000000-0000-4000-8000-000000000002'::uuid AND p_permission_key='registrations';
REVOKE ALL ON SCHEMA auth FROM PUBLIC,p08_ir_service;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT USAGE ON SCHEMA private TO authenticated,p08_ir_service;
REVOKE ALL ON FUNCTION private.p08_runtime_uid() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.p08_runtime_uid() TO p08_ir_service;
CREATE TABLE public.registrations (id uuid PRIMARY KEY,tournament_id uuid,status text,is_reserve boolean,reserve_position integer,created_at timestamptz DEFAULT now());
CREATE TABLE public.registration_evidence (registration_id uuid PRIMARY KEY,reviewer_id uuid,reviewed_at timestamptz,extraction_status text);
INSERT INTO public.registrations(id,tournament_id,status,is_reserve,reserve_position) VALUES
 ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000002','pending',false,null),
 ('00000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000002','pending',false,null),
 ('00000000-0000-4000-8000-000000000013','00000000-0000-4000-8000-000000000002','pending',true,1),
 ('00000000-0000-4000-8000-000000000014','00000000-0000-4000-8000-000000000003','pending',false,null);
INSERT INTO public.registration_evidence(registration_id) SELECT id FROM public.registrations;
GRANT SELECT(id,tournament_id,status,is_reserve,reserve_position,created_at),UPDATE(status,is_reserve,reserve_position) ON public.registrations TO p08_ir_service,authenticated;
GRANT SELECT(registration_id),UPDATE(reviewer_id,reviewed_at,extraction_status) ON public.registration_evidence TO p08_ir_service,authenticated;
\ir ../ops/universal-tournament/p08/CM72-REGISTRATION-REVIEW-ROLLBACK.sql
REVOKE ALL ON FUNCTION public.review_tournament_registration(uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_tournament_registration(uuid,boolean) TO p08_ir_service,authenticated;
SET ROLE p08_ir_service;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $$BEGIN
 BEGIN PERFORM public.review_tournament_registration('00000000-0000-4000-8000-000000000011',true); RAISE EXCEPTION 'Old function unexpectedly passed';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE '%schema auth%' THEN RAISE; END IF; END;
END$$;
RESET ROLE;
\ir ../ops/universal-tournament/p08/CM72-REGISTRATION-REVIEW-CANDIDATE.sql
SET ROLE p08_ir_service;
SELECT public.review_tournament_registration('00000000-0000-4000-8000-000000000011',true);
DO $$BEGIN
 BEGIN PERFORM public.review_tournament_registration('00000000-0000-4000-8000-000000000014',true); RAISE EXCEPTION 'Cross-event accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.review_tournament_registration('00000000-0000-4000-8000-000000000011',true); RAISE EXCEPTION 'Duplicate accepted';
 EXCEPTION WHEN no_data_found THEN NULL; END;
END$$;
SELECT public.review_tournament_registration('00000000-0000-4000-8000-000000000012',false);
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000099',false);
DO $$BEGIN
 BEGIN PERFORM public.review_tournament_registration('00000000-0000-4000-8000-000000000013',true); RAISE EXCEPTION 'Unauthorized accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END$$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SELECT public.review_tournament_registration('00000000-0000-4000-8000-000000000013',true);
RESET ROLE;
DO $$BEGIN
 IF (SELECT count(*) FROM public.registrations WHERE status='approved')<>2 OR (SELECT count(*) FROM public.registrations WHERE status='rejected')<>1 OR (SELECT count(*) FROM public.registration_evidence WHERE reviewer_id='00000000-0000-4000-8000-000000000001')<>3 OR (SELECT is_reserve FROM public.registrations WHERE id='00000000-0000-4000-8000-000000000013') OR has_schema_privilege('p08_ir_service','auth','USAGE') THEN RAISE EXCEPTION 'CM72 invariant failure'; END IF;
END$$;
\ir ../ops/universal-tournament/p08/CM72-REGISTRATION-REVIEW-ROLLBACK.sql
SET ROLE p08_ir_service;
DO $$BEGIN
 BEGIN PERFORM public.review_tournament_registration('00000000-0000-4000-8000-000000000014',true); RAISE EXCEPTION 'Rollback did not restore old behavior';
 EXCEPTION WHEN insufficient_privilege THEN IF SQLERRM NOT LIKE '%schema auth%' THEN RAISE; END IF; END;
END$$;
RESET ROLE;
SELECT 'CM72_REVIEW_ACTOR_SCOPE_AND_ROLLBACK_PASS' AS result;
