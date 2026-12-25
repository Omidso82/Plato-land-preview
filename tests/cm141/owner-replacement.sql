\set ON_ERROR_STOP on
-- Isolated synthetic PG17 fixture. No production players or credentials.
CREATE ROLE authenticated;
CREATE ROLE anon;
CREATE ROLE service_role;
CREATE SCHEMA auth;
CREATE SCHEMA private;
GRANT USAGE ON SCHEMA public,private,auth TO authenticated,anon;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('test.uid',true),'')::uuid$$;
CREATE FUNCTION private.has_role(text[]) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT coalesce(current_setting('test.owner',true),'')='true'$$;
CREATE TABLE auth.users(id uuid PRIMARY KEY,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz);
CREATE TABLE public.profiles(id uuid PRIMARY KEY,plato_id text,display_name text);
CREATE TABLE public.tournaments(id uuid PRIMARY KEY,status text,registration_open boolean,starts_at timestamptz,registration_starts_at timestamptz,registration_ends_at timestamptz,capacity int,platform_settings jsonb,rules text);
CREATE TABLE private.p02_registration_config(tournament_id uuid PRIMARY KEY,series_id uuid,external_series_id uuid,rules jsonb,roster_locked_at timestamptz);
CREATE TABLE private.p03_group_stage(tournament_id uuid);
CREATE TABLE private.p09_group_seeding(tournament_id uuid);
CREATE TABLE public.tournament_knockout_draws(tournament_id uuid);
CREATE TABLE public.player_bans(normalized_plato_id text,active boolean,starts_at timestamptz,ends_at timestamptz,tournament_id uuid);
CREATE TABLE public.registrations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),tournament_id uuid REFERENCES public.tournaments,player_id uuid REFERENCES public.profiles,status text,created_at timestamptz DEFAULT now(),rules_accepted_at timestamptz,evidence_path text,registration_type text,is_reserve boolean,display_name text,plato_id text,team_name text,reserve_position bigint,slot_count int,UNIQUE(tournament_id,player_id));
CREATE TABLE public.registration_members(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),registration_id uuid REFERENCES public.registrations,tournament_id uuid REFERENCES public.tournaments,display_name text,plato_id text,is_captain boolean,created_at timestamptz DEFAULT now());
CREATE TABLE public.audit_logs(actor_id uuid,action text,entity_type text,entity_id text,details jsonb);
CREATE TABLE private.p05_member_change_token(registration_id uuid,tx xid8);
CREATE TABLE private.fixture_awards(registration_id uuid PRIMARY KEY, auth_user_id uuid);
CREATE FUNCTION private.p02_lock_planned_series(uuid) RETURNS void LANGUAGE plpgsql AS $$BEGIN NULL; END$$;
CREATE FUNCTION private.p02_internal_eligible(uuid,text) RETURNS boolean LANGUAGE sql AS $$SELECT $2<>'BANNED'$$;
CREATE FUNCTION private.p02_check_eligible(uuid,text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF NOT private.p02_internal_eligible($1,$2) THEN RAISE EXCEPTION 'ineligible'; END IF; END$$;
CREATE FUNCTION private.p02_validate_members(uuid,uuid) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF (SELECT count(*) FROM public.registration_members m JOIN public.registrations r ON r.id=m.registration_id WHERE m.tournament_id=$1 AND r.id=$2 AND m.plato_id=r.plato_id AND m.is_captain)<>1 THEN RAISE EXCEPTION 'invalid member'; END IF; END$$;
CREATE FUNCTION private.cm115_can_remove_registration(uuid) RETURNS boolean LANGUAGE sql AS $$SELECT private.has_role(ARRAY['owner']) AND auth.uid() IS NOT NULL$$;
CREATE FUNCTION private.can_manage_tournament_section(uuid,text) RETURNS boolean LANGUAGE sql AS $$SELECT private.has_role(ARRAY['owner']) AND auth.uid() IS NOT NULL$$;
CREATE FUNCTION private.p02_fill_capacity_reserves(uuid) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF NOT private.cm115_can_remove_registration($1) THEN RAISE EXCEPTION 'owner role required'; END IF; END$$;
CREATE FUNCTION private.fixture_award() RETURNS trigger LANGUAGE plpgsql AS $$BEGIN IF OLD.status='pending' AND NEW.status='approved' THEN INSERT INTO private.fixture_awards VALUES(NEW.id,NEW.player_id); END IF; RETURN NEW; END$$;
INSERT INTO auth.users(id,email_confirmed_at) SELECT ('00000000-0000-4000-8000-00000000000'||i)::uuid,clock_timestamp()-interval '1 day' FROM generate_series(1,6)i;
INSERT INTO public.profiles VALUES
 ('00000000-0000-4000-8000-000000000001','OLD1','Old 1'),
 ('00000000-0000-4000-8000-000000000002','OLD2','Old 2'),
 ('00000000-0000-4000-8000-000000000003','NEW1','New 1'),
 ('00000000-0000-4000-8000-000000000004','NEW2','New 2'),
 ('00000000-0000-4000-8000-000000000005','BANNED','Ineligible'),
 ('00000000-0000-4000-8000-000000000006','OWNER','Owner');
INSERT INTO public.tournaments VALUES ('00000000-0000-4000-8000-000000000010','published',false,now()+interval '1 day',now()-interval '2 days',now()-interval '1 day',2,'{"require_profile_screenshot":false,"participation":"individual"}','Rules');
INSERT INTO private.p02_registration_config VALUES ('00000000-0000-4000-8000-000000000010',NULL,'00000000-0000-4000-8000-000000000011','{"capacity_unit":"players"}',NULL);
INSERT INTO public.registrations(id,tournament_id,player_id,status,rules_accepted_at,registration_type,is_reserve,display_name,plato_id,slot_count)
 VALUES ('00000000-0000-4000-8000-000000000021','00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000001','approved',now(),'individual',false,'Old 1','OLD1',1),
 ('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000002','approved',now(),'individual',false,'Old 2','OLD2',1);
INSERT INTO public.registration_members(registration_id,tournament_id,display_name,plato_id,is_captain)
 SELECT id,tournament_id,display_name,plato_id,true FROM public.registrations;
\ir ../../supabase/migrations/20261225190000_cm141_owner_individual_replacement.sql
CREATE TRIGGER p02_registration_guard BEFORE INSERT OR DELETE OR UPDATE ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.p02_registration_guard();
CREATE TRIGGER registrations_assign_reserve BEFORE INSERT ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.assign_registration_reserve();
CREATE TRIGGER p02_registration_member_guard BEFORE INSERT OR DELETE OR UPDATE ON public.registration_members FOR EACH ROW EXECUTE FUNCTION private.p02_registration_member_guard();
CREATE TRIGGER p02_withdrawal_promote AFTER UPDATE OF status ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.p02_withdrawal_promote_trigger();
CREATE TRIGGER fixture_award AFTER UPDATE OF status ON public.registrations FOR EACH ROW EXECUTE FUNCTION private.fixture_award();

-- No direct writes without a context, even with maintenance role.
DO $$ BEGIN
 BEGIN UPDATE public.registrations SET status='withdrawn' WHERE plato_id='OLD1'; RAISE EXCEPTION 'unmarked write allowed';
 EXCEPTION WHEN SQLSTATE '55000' THEN NULL; END;
 IF has_table_privilege('authenticated','private.cm141_replacement_context','INSERT')
   OR has_function_privilege('authenticated','private.cm141_replace_core(uuid,uuid,text,text,uuid,text,text,boolean,uuid)','EXECUTE')
   OR has_function_privilege('anon','public.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean)','EXECUTE')
   OR has_function_privilege('service_role','public.cm141_owner_apply(uuid,uuid,text,text,uuid,text,text,boolean)','EXECUTE') THEN RAISE EXCEPTION 'unexpected grant'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('test.uid','00000000-0000-4000-8000-000000000003',false);
DO $$ BEGIN
 BEGIN PERFORM public.cm141_owner_preview('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000021','NEW1'); RAISE EXCEPTION 'non-owner preview allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.cm141_owner_apply('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000021','OLD1','NEW1','00000000-0000-4000-8000-000000000003',md5('Rules'),'test',true); RAISE EXCEPTION 'non-owner apply allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('test.uid','00000000-0000-4000-8000-000000000006',false);
SELECT set_config('test.owner','true',false);
DO $$ DECLARE p record; BEGIN
 SELECT * INTO STRICT p FROM public.cm141_owner_preview('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000021','new1');
 IF p.incoming_plato_id<>'NEW1' OR p.outgoing_plato_id<>'OLD1' THEN RAISE EXCEPTION 'preview wrong'; END IF;
 BEGIN PERFORM public.cm141_owner_apply('00000000-0000-4000-8000-000000000010',p.outgoing_id,p.outgoing_plato_id,p.incoming_plato_id,p.incoming_player,p.rules_hash,'test',false); RAISE EXCEPTION 'no consent accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.cm141_owner_apply('00000000-0000-4000-8000-000000000010',p.outgoing_id,p.outgoing_plato_id,p.incoming_plato_id,p.incoming_player,'wrong','test',true); RAISE EXCEPTION 'stale rules accepted';
 EXCEPTION WHEN SQLSTATE '55000' THEN NULL; END;
 BEGIN PERFORM public.cm141_owner_preview('00000000-0000-4000-8000-000000000010',p.outgoing_id,'BANNED'); RAISE EXCEPTION 'ban skipped';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.cm141_owner_apply('00000000-0000-4000-8000-000000000010',p.outgoing_id,p.outgoing_plato_id,p.incoming_plato_id,p.incoming_player,p.rules_hash,'test owner attests',true);
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.registrations WHERE status='approved')<>2
 OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE plato_id='OLD1' AND status='withdrawn')
 OR NOT EXISTS(SELECT 1 FROM public.registrations WHERE plato_id='NEW1' AND status='approved')
 OR (SELECT count(*) FROM private.fixture_awards)<>1
 OR (SELECT count(*) FROM public.audit_logs WHERE action='owner_attested_individual_replacement' AND actor_id='00000000-0000-4000-8000-000000000006')<>1
 OR EXISTS(SELECT 1 FROM private.cm141_replacement_context) THEN RAISE EXCEPTION 'first replacement invalid'; END IF;
END $$;
SELECT set_config('test.uid','',false);
SELECT set_config('test.owner','false',false);
-- Maintenance only; rollback of invalid second item must preserve entire batch.
BEGIN;
SELECT private.cm141_replace_core('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000022','OLD2','NEW2','00000000-0000-4000-8000-000000000004',md5('Rules'),'approved maintenance',true,NULL);
ROLLBACK;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.registrations WHERE plato_id='OLD2' AND status='approved') OR EXISTS(SELECT 1 FROM public.registrations WHERE plato_id='NEW2') THEN RAISE EXCEPTION 'rollback failed'; END IF;
END $$;
UPDATE private.p02_registration_config SET roster_locked_at=now();
DO $$ BEGIN
 BEGIN PERFORM private.cm141_replace_core('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000022','OLD2','NEW2','00000000-0000-4000-8000-000000000004',md5('Rules'),'approved maintenance',true,NULL); RAISE EXCEPTION 'locked allowed';
 EXCEPTION WHEN SQLSTATE '55000' THEN NULL; END;
END $$;
UPDATE private.p02_registration_config SET roster_locked_at=NULL;
SELECT private.cm141_replace_core('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000022','OLD2','NEW2','00000000-0000-4000-8000-000000000004',md5('Rules'),'approved maintenance',true,NULL);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.registrations WHERE status='approved')<>2
 OR (SELECT count(*) FROM public.registrations WHERE status='withdrawn')<>2
 OR (SELECT count(*) FROM public.registration_members)<>4
 OR (SELECT count(*) FROM private.fixture_awards)<>2
 OR (SELECT count(*) FROM public.audit_logs WHERE action='owner_attested_individual_replacement')<>2
 OR EXISTS(SELECT 1 FROM private.cm141_replacement_context)
 OR EXISTS(SELECT 1 FROM public.tournaments WHERE registration_open)
 OR EXISTS(SELECT 1 FROM private.p02_registration_config WHERE roster_locked_at IS NOT NULL) THEN RAISE EXCEPTION 'final verification failed'; END IF;
END $$;
SELECT 'CM141 checks PASS' result;
