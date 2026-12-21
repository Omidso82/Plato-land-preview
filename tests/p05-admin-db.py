"""Run the P05 fixture against a disposable Unix-socket-only PostgreSQL 17 cluster."""
import os
import re
import subprocess
from pathlib import Path

import psycopg

root = Path(__file__).resolve().parents[1]
socket = Path(os.environ["P05_PG_SOCKET"]).resolve()
if not socket.is_relative_to("/tmp"):
    raise SystemExit("A disposable PostgreSQL Unix socket under /tmp is required")
dsn = f"host={socket} port=55432 user=postgres dbname="
database = os.environ.get('P05_PG_DATABASE', 'p05_fixture')
if not re.fullmatch(r'p05_[a-z0-9_]+', database):
    raise SystemExit('A disposable P05 database name is required')

def sql(name):
    return re.sub(r'^\\set .*\n','',(root/name).read_text(),flags=re.M)
with psycopg.connect(dsn+'postgres',autocommit=True) as db:
    if not db.execute("show server_version").fetchone()[0].startswith("17."):
        raise SystemExit("PostgreSQL 17 is required")
    if db.execute("show listen_addresses").fetchone()[0]:
        raise SystemExit("Disable TCP in the isolated test cluster")
    db.execute("""do $$ begin
      if not exists (select from pg_roles where rolname='anon') then create role anon; end if;
      if not exists (select from pg_roles where rolname='authenticated') then create role authenticated; end if;
      if not exists (select from pg_roles where rolname='service_role') then create role service_role; end if;
      if not exists (select from pg_roles where rolname='p08_ir_service') then create role p08_ir_service nologin noinherit nosuperuser nocreatedb nocreaterole nobypassrls; end if;
    end $$;""")
    if db.execute("select exists(select 1 from pg_roles where rolname='p08_match_writer')").fetchone()[0]:
        raise SystemExit('Use a cluster without a pre-existing P08 writer role')
    db.execute(f'create database {database} template template0 owner postgres')
try:
    with psycopg.connect(dsn+database,autocommit=True) as db:
        setup=re.sub(r'^create role .*;\n','',sql('tests/p02-registration-bootstrap.sql'),flags=re.M)
        db.execute(setup)
        db.execute('alter table public.registrations add display_name text; alter table public.tournaments add created_at timestamptz default now(), add series_name text; create table auth.users(id uuid primary key); drop table public.tournament_knockout_draws;')
        db.execute("insert into auth.users values(fi(90));")
        db.execute(sql('supabase/migrations/20261211210000_general_tournament_knockout.sql'))
        db.execute(sql('supabase/migrations/20261214010000_mench_knockout_public_recovery.sql'))
        db.execute(sql('ops/universal-tournament/p02/20261216010000_tournament_registration_candidate.sql'))
        db.execute('set session_replication_role=replica')
        db.execute(sql('tests/p03-storage-test.sql'))
        db.execute(sql('tests/p04-knockout-fixture.sql'))
        db.execute('set session_replication_role=origin')
        db.execute(sql('ops/universal-tournament/p03/20261216020000_group_storage_candidate.sql'))
        db.execute(sql('ops/universal-tournament/p04/20261216030000_versioned_knockout_candidate.sql'))
        legacy = sql('supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql')
        db.execute(re.search(r"^CREATE OR REPLACE FUNCTION private.assign_registration_reserve\(\).*?^\$function\$;", legacy,re.M|re.S).group())
        db.execute("create trigger registrations_assign_reserve before insert on public.registrations for each row execute function private.assign_registration_reserve()")
        scoped = sql('supabase/migrations/20261101003738_add_scoped_tournament_manager_section_permissions.sql')
        db.execute(re.search(r"^create or replace function public.review_tournament_registration\(.*?^\$function\$;",scoped,re.M|re.S).group())
        db.execute(sql('tests/p05-admin-fixture.sql'))
        db.execute(sql('ops/universal-tournament/p05/20261216040000_adaptive_admin_candidate.sql'))
        db.execute(sql('ops/universal-tournament/p08/CM62-GROUP-SEEDING-CANDIDATE.sql'))
        db.execute("create table public.tournament_manager_access(tournament_id uuid,user_id uuid,permissions_configured boolean); create table public.tournament_manager_section_permissions(tournament_id uuid,user_id uuid,permission_key text);")
        removal_sql=sql('ops/universal-tournament/p08/CM115-REMOVAL-ACCESS-CANDIDATE.sql')
        db.execute(re.search(r"^create or replace function private.cm115_can_remove_registration\(.*?^grant execute on function private.cm115_can_remove_registration\(uuid\) to authenticated,p08_ir_service;",removal_sql,re.M|re.S).group())
        db.execute(sql('ops/universal-tournament/p08/CM115-REGISTRATION-STATS-CANDIDATE.sql'))
        db.execute("""alter table public.matches enable row level security;
          alter table public.tournament_results enable row level security;
          create policy fixture_legacy_matches on public.matches to authenticated using(true) with check(true);
        """)
        print(db.execute('show server_version').fetchone()[0],flush=True)
    if os.environ.get("P05_BROWSER_FIXTURE") == "true":
        subprocess.run(["deno","run","--no-lock","--node-modules-dir=none","--allow-env","--allow-net",
                        "--allow-read",f"--allow-write={socket}","tests/p05-browser-fixture.ts"],cwd=root,check=True)
    else:
        subprocess.run(["deno", "test", "--no-lock", "--node-modules-dir=none", "--allow-env",
                    "--allow-net", f"--allow-read={socket}", f"--allow-write={socket}",
                    "tests/p05-admin-postgres.test.ts"], cwd=root, check=True)
finally:
    with psycopg.connect(dsn+'postgres',autocommit=True) as db:
        db.execute(f'drop database {database} with (force)')
        db.execute('drop role if exists p08_match_writer')
