#!/usr/bin/env bash
set -euo pipefail

database=${1:?Synthetic database name required}
: "${RUNNER_TEMP:?GitHub runner temporary directory required}"
: "${PGPORT:?Isolated PostgreSQL port required}"
: "${PGPASSWORD:?Synthetic PostgreSQL password required}"

bin=/usr/lib/postgresql/17/bin
if [[ ! -x "$bin/initdb" ]]; then
  sudo install -d -m 0755 /usr/share/postgresql-common/pgdg
  curl --fail --silent --show-error --retry 3 https://www.postgresql.org/media/keys/ACCC4CF8.asc     | sudo tee /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc >/dev/null
  . /etc/os-release
  echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main"     | sudo tee /etc/apt/sources.list.d/plato-ci-pgdg.list >/dev/null
  sudo apt-get -o Acquire::Retries=3 update
  sudo apt-get -o Acquire::Retries=3 install -y --no-install-recommends postgresql-17
fi

if [[ "${PLATO_CI_SOCKET_ONLY:-false}" == "true" ]]; then
  cluster=$(mktemp -d /tmp/plato-pg17.XXXXXX)
else
  cluster=$(mktemp -d "$RUNNER_TEMP/plato-pg17.XXXXXX")
fi
pwfile="$cluster/password"
(umask 077; printf '%s\n' "$PGPASSWORD" > "$pwfile")
trap 'rm -f -- "$pwfile"' EXIT
"$bin/initdb" -D "$cluster/data" -U postgres --auth-local=trust --auth-host=scram-sha-256 --pwfile="$pwfile" --locale=C --encoding=UTF8
if [[ "${PLATO_CI_SOCKET_ONLY:-false}" == "true" ]]; then
  "$bin/pg_ctl" -D "$cluster/data" -l "$cluster/server.log" -o "-c listen_addresses='' -p $PGPORT -k $cluster" -w start
  host=$cluster
  printf 'P05_PG_SOCKET=%s\n' "$cluster" >> "${GITHUB_ENV:?GitHub environment file required}"
else
  "$bin/pg_ctl" -D "$cluster/data" -l "$cluster/server.log" -o "-h 127.0.0.1 -p $PGPORT -k $cluster" -w start
  host=127.0.0.1
fi
"$bin/createdb" -h "$host" -U postgres "$database"
major=$("$bin/psql" -h "$host" -U postgres -d "$database" -Atc "select current_setting('server_version_num')::int / 10000")
[[ "$major" == 17 ]]
