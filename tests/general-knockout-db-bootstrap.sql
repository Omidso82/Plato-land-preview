\set ON_ERROR_STOP on
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
CREATE TABLE public.user_roles(user_id uuid NOT NULL REFERENCES auth.users(id),role text NOT NULL);
CREATE OR REPLACE FUNCTION private.can_manage_tournament_section(p_tournament_id uuid,p_permission_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
  SELECT auth.uid() IS NOT NULL AND p_permission_key='results' AND EXISTS (
    SELECT 1 FROM public.user_roles r WHERE r.user_id=auth.uid() AND r.role IN ('owner','مالک کل','results_manager')
  )
$$;
CREATE TABLE public.tournaments(
  id uuid PRIMARY KEY,title text NOT NULL,status text NOT NULL,registration_open boolean NOT NULL DEFAULT false,
  registration_starts_at timestamptz,registration_ends_at timestamptz,starts_at timestamptz,series_name text,game_type text,platform_settings jsonb NOT NULL DEFAULT '{}'::jsonb,created_at timestamptz DEFAULT now(),updated_at timestamptz DEFAULT now()
);
CREATE TABLE public.registrations(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),tournament_id uuid NOT NULL REFERENCES public.tournaments(id),
  status text NOT NULL, is_reserve boolean NOT NULL DEFAULT false, registration_type text NOT NULL DEFAULT 'individual',
  display_name text NOT NULL,plato_id text NOT NULL,player_id uuid
);
GRANT USAGE ON SCHEMA public,auth,private TO anon,authenticated,service_role;
GRANT SELECT ON public.user_roles,public.tournaments,public.registrations TO anon,authenticated,service_role;

CREATE TABLE public.tournament_results(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),tournament_id uuid NOT NULL,player_id uuid,points numeric DEFAULT 0,
  wins integer DEFAULT 0,losses integer DEFAULT 0,score_for integer DEFAULT 0,score_against integer DEFAULT 0,
  placement integer,updated_at timestamptz DEFAULT now()
);
