#!/usr/bin/env bash
# PostgreSQL 17 fixture only. No connection to a hosted database is used.
set -euo pipefail
cd "$(dirname "$0")/.."
container="plato-football-r03-$$"
trap 'docker rm -fv "$container" >/dev/null 2>&1 || true' EXIT
docker run -d --network none --log-driver none --name "$container" \
  -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine >/dev/null
for _ in {1..30}; do
  if docker exec "$container" pg_isready -h 127.0.0.1 -q; then break; fi
  sleep 1
done
{
  sed '/^BEGIN;$/,$d' tests/tournament-lifecycle-integration.sql
  cat <<'SQL'
create table auth.users(id uuid primary key);
alter table public.tournaments add column created_at timestamptz default now();
create table public.competition_snapshots(
  tournament_id uuid primary key references public.tournaments(id), snapshot jsonb not null,
  updated_by uuid not null references auth.users(id), updated_at timestamptz not null default now()
);
alter table public.competition_snapshots enable row level security;
grant select,insert,update,delete on public.competition_snapshots to authenticated;
create policy snapshots_owner on public.competition_snapshots for all to authenticated
  using (private.can_manage_tournament_section(tournament_id,'groups'));
create table public.tournament_results(id uuid primary key default gen_random_uuid(),tournament_id uuid);
SQL
  cat supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql \
    supabase/migrations/20261211210000_general_tournament_knockout.sql \
    supabase/migrations/20261214010000_mench_knockout_public_recovery.sql \
    supabase/migrations/20261214020000_mench_knockout_safe_reset.sql \
    supabase/migrations/20261215030100_public_knockout_visibility_guard.sql \
    supabase/migrations/20261217120000_football_s1_group_integration.sql \
    tests/football-s1-integration.sql
} | docker exec -i "$container" psql -X -q -U postgres -v ON_ERROR_STOP=1
