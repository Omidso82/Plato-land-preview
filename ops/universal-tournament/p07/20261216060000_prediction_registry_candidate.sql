begin;
-- Explicit, per-event release allowlist. No entries are seeded and client roles
-- cannot change it. Legacy event rows and the official draw stay authoritative.
create table private.p07_legacy_mench_event (
  tournament_id uuid primary key references private.p02_legacy_tournament_link(tournament_id)
);
alter table private.p07_legacy_mench_event enable row level security;
revoke all on private.p07_legacy_mench_event from public, anon, authenticated, service_role;
create table private.p07_question (
  id uuid primary key default gen_random_uuid(),
  tournament_id uuid not null references public.tournaments(id),
  title text not null,
  status text not null default 'draft' check (status in ('draft','published','closed')),
  closes_at timestamptz not null,
  spec jsonb not null
);
create index on private.p07_question(tournament_id);
create table private.p07_answer (
  question_id uuid not null references private.p07_question(id),
  user_id uuid not null,
  answer jsonb not null,
  submitted_at timestamptz not null default clock_timestamp(),
  primary key(question_id,user_id)
);
create table private.p07_custom_key (
  question_id uuid not null references private.p07_question(id),
  revision integer not null check(revision>0),
  answer text not null,
  reason text not null,
  actor uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(question_id,revision)
);
create table private.p07_evaluation (
  question_id uuid not null references private.p07_question(id),
  source_key text not null,
  evaluation jsonb not null,
  actor uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(question_id,source_key)
);
create table private.p07_registry_roster (
  tournament_id uuid not null references public.tournaments(id),
  registration_id uuid not null references public.registrations(id),
  player_id uuid not null references public.plato_land_temp_players(id),
  team_name text,
  captain boolean not null,
  locked_at timestamptz not null,
  primary key(tournament_id,player_id)
);
create table private.p07_registry_revision (
  tournament_id uuid not null references public.tournaments(id),
  source_revision integer not null,
  placements jsonb not null,
  actor uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(tournament_id,source_revision)
);
alter table private.p07_question enable row level security;
alter table private.p07_answer enable row level security;
alter table private.p07_custom_key enable row level security;
alter table private.p07_evaluation enable row level security;
alter table private.p07_registry_roster enable row level security;
alter table private.p07_registry_revision enable row level security;
revoke all on private.p07_question,private.p07_answer,private.p07_custom_key,private.p07_evaluation,
  private.p07_registry_roster,private.p07_registry_revision from public,anon,authenticated,service_role;
commit;
