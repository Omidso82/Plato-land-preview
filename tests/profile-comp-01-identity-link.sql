-- Synthetic-only proof of the proposed legacy-history identity model.
-- Does not apply or exercise a Production migration and contains no player data.
\set ON_ERROR_STOP on
BEGIN;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $$;
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

CREATE TABLE public.user_roles (user_id uuid NOT NULL, role text NOT NULL, PRIMARY KEY(user_id, role));
CREATE TABLE public.profiles (id uuid PRIMARY KEY REFERENCES auth.users(id), plato_id text NOT NULL);

-- These fixture tables mirror the existing central temporary bank's identity,
-- event-entry and historical-ID concepts. No registration/result rows are edited.
CREATE TABLE public.plato_land_temp_players (
  id uuid PRIMARY KEY,
  plato_id text NOT NULL,
  auth_user_id uuid UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT,
  linked_by uuid REFERENCES auth.users(id),
  linked_at timestamptz,
  CHECK ((auth_user_id IS NULL) = (linked_at IS NULL)),
  CHECK ((auth_user_id IS NULL) = (linked_by IS NULL))
);
CREATE TABLE public.plato_land_temp_player_id_history (
  player_id uuid NOT NULL REFERENCES public.plato_land_temp_players(id),
  plato_id_normalized text PRIMARY KEY,
  ended_at timestamptz
);
CREATE TABLE public.plato_land_temp_player_entries (
  id uuid PRIMARY KEY,
  player_id uuid NOT NULL REFERENCES public.plato_land_temp_players(id),
  event_key text NOT NULL CHECK (event_key IN ('series2','series3')),
  registration_status text NOT NULL,
  registered_at timestamptz NOT NULL,
  UNIQUE(event_key, player_id)
);
CREATE TABLE public.plato_land_series4_registration_requests (
  id uuid PRIMARY KEY,
  plato_id_normalized text NOT NULL,
  registration_status text NOT NULL CHECK (registration_status IN ('main','waitlist','withdrawn')),
  created_at timestamptz NOT NULL
);
CREATE TABLE public.plato_land_temp_player_identity_audit (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  player_id uuid NOT NULL,
  auth_user_id uuid NOT NULL,
  changed_by uuid NOT NULL,
  evidence_ref text NOT NULL,
  action text NOT NULL CHECK (action IN ('link')),
  changed_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.plato_land_temp_players, public.plato_land_temp_player_id_history,
  public.plato_land_temp_player_entries, public.plato_land_series4_registration_requests,
  public.plato_land_temp_player_identity_audit FROM PUBLIC, anon, authenticated;
ALTER TABLE public.plato_land_temp_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.plato_land_temp_player_id_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.plato_land_temp_player_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.plato_land_series4_registration_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.plato_land_temp_player_identity_audit ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION public.owner_link_temp_player(p_player_id uuid, p_auth_user_id uuid, p_evidence_ref text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.user_roles r WHERE r.user_id = auth.uid() AND r.role IN ('owner','مالک کل')
  ) THEN RAISE EXCEPTION 'owner_required' USING ERRCODE = '42501'; END IF;
  IF p_evidence_ref IS NULL OR length(btrim(p_evidence_ref)) < 8 THEN
    RAISE EXCEPTION 'independent_evidence_reference_required' USING ERRCODE = '22023';
  END IF;
  UPDATE public.plato_land_temp_players
     SET auth_user_id = p_auth_user_id, linked_by = auth.uid(), linked_at = now()
   WHERE id = p_player_id AND auth_user_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'identity_missing_or_already_linked' USING ERRCODE = '23505'; END IF;
  INSERT INTO public.plato_land_temp_player_identity_audit(player_id,auth_user_id,changed_by,evidence_ref,action)
  VALUES (p_player_id,p_auth_user_id,auth.uid(),btrim(p_evidence_ref),'link');
END;
$$;
REVOKE ALL ON FUNCTION public.owner_link_temp_player(uuid,uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.owner_link_temp_player(uuid,uuid,text) TO authenticated;

CREATE FUNCTION public.my_legacy_tournament_history()
RETURNS TABLE(event_key text, source_id uuid, registration_status text, registered_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT e.event_key, e.id, e.registration_status, e.registered_at
    FROM public.plato_land_temp_player_entries e
    JOIN public.plato_land_temp_players p ON p.id = e.player_id
   WHERE auth.uid() IS NOT NULL AND p.auth_user_id = auth.uid()
  UNION ALL
  SELECT 'series4', r.id, r.registration_status, r.created_at
    FROM public.plato_land_series4_registration_requests r
    JOIN public.plato_land_temp_player_id_history h
      ON h.plato_id_normalized = r.plato_id_normalized
    JOIN public.plato_land_temp_players p ON p.id = h.player_id
   WHERE auth.uid() IS NOT NULL AND p.auth_user_id = auth.uid()
$$;
REVOKE ALL ON FUNCTION public.my_legacy_tournament_history() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_legacy_tournament_history() TO authenticated;

INSERT INTO auth.users VALUES
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003'),
  ('00000000-0000-0000-0000-000000000004');
INSERT INTO public.user_roles VALUES
  ('00000000-0000-0000-0000-000000000001','owner'),
  ('00000000-0000-0000-0000-000000000002','manager');
INSERT INTO public.profiles VALUES
  ('00000000-0000-0000-0000-000000000003','unlinked-plato-id'),
  ('00000000-0000-0000-0000-000000000004','same-plato-id-is-not-proof');
INSERT INTO public.plato_land_temp_players(id,plato_id) VALUES
  ('10000000-0000-0000-0000-000000000001','player-one'),
  ('10000000-0000-0000-0000-000000000002','player-two'),
  ('10000000-0000-0000-0000-000000000003','unlinked-plato-id');
INSERT INTO public.plato_land_temp_player_id_history VALUES
  ('10000000-0000-0000-0000-000000000001','player-one',NULL),
  ('10000000-0000-0000-0000-000000000001','player-one-old',now()),
  ('10000000-0000-0000-0000-000000000002','player-two',NULL),
  ('10000000-0000-0000-0000-000000000003','unlinked-plato-id',NULL);
INSERT INTO public.plato_land_temp_player_entries VALUES
  ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','series2','main','2026-01-01'),
  ('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','series3','waitlist','2026-02-01'),
  ('20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000002','series3','main','2026-03-01');
INSERT INTO public.plato_land_series4_registration_requests VALUES
  ('30000000-0000-0000-0000-000000000001','player-one','main','2026-04-01'),
  ('30000000-0000-0000-0000-000000000004','player-one-old','withdrawn','2026-04-01 12:00'),
  ('30000000-0000-0000-0000-000000000002','player-two','waitlist','2026-04-02'),
  ('30000000-0000-0000-0000-000000000003','unlinked-plato-id','main','2026-04-03');

-- Owner attests via independent evidence. A profile Plato ID match is not used.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT public.owner_link_temp_player('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004','verified-evidence-001');
SELECT public.owner_link_temp_player('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','verified-evidence-002');
DO $$ BEGIN
  BEGIN
    PERFORM public.owner_link_temp_player('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000004','verified-evidence-003');
    RAISE EXCEPTION 'conflicting Auth UID was accepted';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
  IF has_function_privilege('anon','public.my_legacy_tournament_history()','EXECUTE') THEN
    RAISE EXCEPTION 'anon can execute personal history';
  END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$ BEGIN
  BEGIN
    PERFORM public.owner_link_temp_player('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','verified-evidence-004');
    RAISE EXCEPTION 'manager linked a historical identity';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- The owner sees only the owner-linked canonical player, independent of role.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.my_legacy_tournament_history();
  IF n <> 4 THEN RAISE EXCEPTION 'owner personal history expected 4 rows (series 2, 3 and both current/old series 4 IDs), got %', n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE event_key='series2' AND registration_status='main')
     OR NOT EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE event_key='series3' AND registration_status='waitlist')
     OR NOT EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE event_key='series4' AND registration_status='withdrawn') THEN
    RAISE EXCEPTION 'event or registration status was not preserved';
  END IF;
END $$;

-- A manager sees only that manager's own linked records, not all player history.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.my_legacy_tournament_history();
  IF n <> 2 THEN RAISE EXCEPTION 'manager personal history expected 2 rows, got %', n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE source_id='20000000-0000-0000-0000-000000000003')
     OR NOT EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE source_id='30000000-0000-0000-0000-000000000002')
     OR EXISTS (SELECT 1 FROM public.my_legacy_tournament_history() WHERE source_id IN (
      '20000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000004')) THEN
    RAISE EXCEPTION 'manager received another player history';
  END IF;
END $$;

-- A profile Plato ID equal to an unlinked bank ID yields no history.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.my_legacy_tournament_history()) THEN
    RAISE EXCEPTION 'unlinked account received records based on Plato ID alone';
  END IF;
END $$;

-- No direct reads or writes are granted on the identity bank/audit tables.
DO $$ BEGIN
  IF has_table_privilege('authenticated','public.plato_land_temp_players','SELECT')
     OR has_table_privilege('authenticated','public.plato_land_temp_player_identity_audit','SELECT')
     OR has_table_privilege('authenticated','public.plato_land_temp_player_identity_audit','INSERT') THEN
    RAISE EXCEPTION 'authenticated direct access to private identity data exists';
  END IF;
END $$;

RESET ROLE;
DO $$ BEGIN
  IF (SELECT count(*) FROM public.plato_land_temp_player_identity_audit) <> 2 THEN
    RAISE EXCEPTION 'conflicting Auth UID created an audit row';
  END IF;
  IF (SELECT auth_user_id FROM public.plato_land_temp_players WHERE id='10000000-0000-0000-0000-000000000003') IS NOT NULL THEN
    RAISE EXCEPTION 'conflicting Auth UID was persisted';
  END IF;
END $$;
ROLLBACK;
\echo PROFILE_COMP_01_SYNTHETIC_RLS_IDENTITY_TEST=PASS
