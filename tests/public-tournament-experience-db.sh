#!/usr/bin/env bash
# Emit synthetic browser fixtures from an isolated PostgreSQL 17 container.
set -euo pipefail
cd "$(dirname "$0")/.."
container="plato-r09-fixtures-$$"
trap 'docker rm -fv "$container" >/dev/null 2>&1 || true' EXIT
docker run -d --network none --log-driver none --name "$container" \
  -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine >/dev/null
for _ in {1..30}; do
  if docker exec "$container" pg_isready -h 127.0.0.1 -q; then break; fi
  sleep 1
done
{
  cat tests/general-knockout-db-bootstrap.sql
  printf '%s\n' 'alter table public.tournaments add description text, add rules text, add capacity integer, add prize_details jsonb;'
  sed -n '/^CREATE OR REPLACE FUNCTION private.is_tournament_public(/,/^\$function\$;/p' \
    supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql
  cat supabase/migrations/20261211210000_general_tournament_knockout.sql \
    supabase/migrations/20261214010000_mench_knockout_public_recovery.sql \
    supabase/migrations/20261214020000_mench_knockout_safe_reset.sql \
    supabase/migrations/20261215030000_public_tournament_experience.sql \
    supabase/migrations/20261215030100_public_knockout_visibility_guard.sql
} | docker exec -i "$container" psql -X -q -U postgres -v ON_ERROR_STOP=1 >/dev/null
docker exec -i "$container" psql -X -q -U postgres -v ON_ERROR_STOP=1 \
  < tests/public-knockout-visibility.sql >&2
docker exec -i "$container" psql -X -qAt -U postgres -v ON_ERROR_STOP=1 \
  < tests/public-tournament-experience-fixtures.sql
