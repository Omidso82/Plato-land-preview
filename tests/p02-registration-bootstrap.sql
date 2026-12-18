\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema private;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('fixture.uid', true),'')::uuid
$$;
create function private.has_role(text[]) returns boolean language sql stable as $$
 select current_setting('fixture.role', true) = any($1)
$$;
create function private.can_manage_tournament_section(uuid,text) returns boolean language sql stable as $$
 select private.has_role(array['owner']) or
   (private.has_role(array['manager']) and $2='registrations' and $1::text = current_setting('fixture.managed',true))
$$;
create function public.fi(n integer) returns uuid language sql immutable as $$
 select ('00000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid
$$;
create table public.tournaments (
 id uuid primary key, game_type text, status text, registration_open boolean default false,
 registration_starts_at timestamptz, registration_ends_at timestamptz, starts_at timestamptz, capacity int,
 platform_settings jsonb not null
);
create table public.tournament_knockout_draws(tournament_id uuid primary key references public.tournaments);
create table public.plato_land_league_series(
 id uuid primary key, league_code text, series_number integer, lifecycle_status text,
 registration_source_table text, registration_source_key text
);
create table public.registrations (
 id uuid primary key, tournament_id uuid not null references public.tournaments, player_id uuid not null,
 plato_id text not null, status text not null default 'pending', registration_type text not null,
 is_reserve boolean not null default false, slot_count int not null default 1,
 reserve_position bigint, created_at timestamptz not null default clock_timestamp()
);
create table public.registration_members(
 registration_id uuid references public.registrations,
 tournament_id uuid references public.tournaments,
 plato_id text not null, is_captain boolean not null
);
create table private.fixture_suspensions(series_id uuid, plato_id text);
create function private.plato_land_check_suspension(uuid,text) returns jsonb language sql stable as $$
 select jsonb_build_object('status',case when exists(
   select 1 from private.fixture_suspensions where series_id=$1 and plato_id=$2) then 'suspended' else 'eligible' end)
$$;
grant usage on schema public,auth,private to authenticated,anon;
grant select,insert,update on public.registrations,public.registration_members to authenticated;
grant select on public.tournaments to authenticated;

create table public.registration_evidence (registration_id uuid, reviewer_id uuid, reviewed_at timestamptz, extraction_status text);
grant select,update on public.registration_evidence to authenticated;
