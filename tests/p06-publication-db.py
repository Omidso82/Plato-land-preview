"""Run the P06/P07 fixture against a disposable Unix-socket-only PostgreSQL 17 cluster."""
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
def sql(name):
    return re.sub(r'^\\set .*\n','',(root/name).read_text(),flags=re.M)
c2 = os.environ.get('P08_C2_FIXTURE') == 'true'
c3 = os.environ.get('P08_C3_FIXTURE') == 'true'
p07 = c2 or c3 or os.environ.get("P07_FIXTURE") == "true"
cm102 = os.environ.get('CM102_FOCUSED_TEST') == 'true'
if cm102 and p07:
    raise SystemExit('CM102 fixture must run alone')
database = 'p07_fixture' if p07 else 'p06_fixture'
with psycopg.connect(dsn+'postgres',autocommit=True) as db:
    if not db.execute("show server_version").fetchone()[0].startswith("17."):
        raise SystemExit("PostgreSQL 17 is required")
    if db.execute("show listen_addresses").fetchone()[0]:
        raise SystemExit("Disable TCP in the isolated test cluster")
    db.execute("""do $$ begin
      if not exists (select from pg_roles where rolname='anon') then create role anon; end if;
      if not exists (select from pg_roles where rolname='authenticated') then create role authenticated; end if;
      if not exists (select from pg_roles where rolname='service_role') then create role service_role; end if;
    end $$;""")
    if db.execute("select exists(select 1 from pg_roles where rolname='p08_match_writer')").fetchone()[0]:
        raise SystemExit('Use a cluster without a pre-existing P08 writer role')
    if not p07:
        if db.execute("select exists(select 1 from pg_roles where rolname='p08_ir_service')").fetchone()[0]:
            raise SystemExit('Use a cluster without a pre-existing CM102 runtime role')
        db.execute('create role p08_ir_service nologin')
    db.execute(f"create database {database} template template0 owner postgres")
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
        lifecycle=sql('supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql')
        db.execute(re.search(r"^CREATE OR REPLACE FUNCTION private.is_tournament_public\(.*?^\$function\$;",lifecycle,re.M|re.S).group())
        for table in ("registrations", "registration_members", "matches", "tournament_results"):
            db.execute(f"alter table public.{table} enable row level security")
            db.execute(f"grant select on public.{table} to anon")
            db.execute(f"create policy fixture_public on public.{table} for select to anon,authenticated using(true)")
        db.execute(sql('ops/universal-tournament/p06/20261216050000_publication_candidate.sql'))
        if not p07:
            db.execute('grant usage on schema private to p08_ir_service')
            db.execute("""alter function private.can_manage_tournament_section(uuid,text) security definer;
                create function private.p08_runtime_uid() returns uuid language sql stable set search_path='' return auth.uid();
                create function private.p08_core_managed(event_id uuid,sections text[]) returns boolean language sql stable set search_path='' as $$ select private.p08_runtime_uid() is not null and exists(select from private.p02_registration_config c where c.tournament_id=event_id) and exists(select from unnest(sections) s where private.can_manage_tournament_section(event_id,s)) $$;
                grant select on private.p02_registration_config to p08_ir_service;
                create function private.can_manage_tournament(uuid) returns boolean language sql stable security definer set search_path='' return private.can_manage_tournament_section($1,'results');
                grant execute on function private.can_manage_tournament(uuid) to p08_ir_service;
                create policy p08_core_config_read on private.p02_registration_config for select to p08_ir_service using (auth.uid() is not null and (select private.has_role(array['owner']) or private.can_manage_tournament(tournament_id)));
                alter function private.has_role(text[]) security definer;
                alter function private.is_tournament_public(uuid) security definer;
                grant execute on function private.p08_core_managed(uuid,text[]), private.p08_runtime_uid(), private.can_manage_tournament_section(uuid,text), private.has_role(text[]), private.is_tournament_public(uuid) to p08_ir_service;""")
            if cm102:
                # Match the existing owner publication and managed-event runtime boundary.
                # All tables and rows are synthetic and disposable; no lifecycle mutation is needed.
                db.execute("""grant select(id,title,status,platform_settings) on public.tournaments to p08_ir_service;
                    grant update(status) on public.tournaments to p08_ir_service;
                    alter table public.tournaments enable row level security;
                    create policy p08_core_tournament_read on public.tournaments for select to p08_ir_service
                     using (private.p08_core_managed(id,array['registrations','groups','schedule','results']));
                    create policy p08_core_tournament_update on public.tournaments for update to p08_ir_service
                     using (private.p08_core_managed(id,array['registrations','groups','schedule','results']))
                     with check (private.p08_core_managed(id,array['registrations']) and (select private.has_role(array['owner'])));
                    grant select on public.registrations to p08_ir_service;
                    create policy p08_core_registration_read on public.registrations for select to p08_ir_service
                     using (private.p08_core_managed(tournament_id,array['registrations']) or
                       (status in ('approved','registered') and not is_reserve and private.p08_core_managed(tournament_id,array['groups','schedule','results'])));
                    """)
                db.execute(sql('ops/universal-tournament/p08/P06-RUNTIME-ACCESS-CANDIDATE.sql'))
            db.execute(sql('supabase/migrations/20261220113500_cm102_p06_telegram_destinations.sql'))
        if p07:
            db.execute("alter table public.plato_land_league_series add column if not exists series_name text")
            db.execute("create table public.user_roles(user_id uuid,role text); insert into public.user_roles values(fi(90),'owner')")
            registry = sql('supabase/migrations/20261120104404_plato_land_temporary_player_registry_and_history.sql')
            db.execute(registry.split('create or replace function public.plato_land_temp_capture_registration')[0])
            db.execute(sql('tests/p07-registry-fixture.sql'))
            suspension = sql('supabase/migrations/20261203155011_temporary_player_id_change.sql')
            db.execute(re.search(r'^create or replace function public.plato_land_temp_player_suspension_history.*?^grant execute .*?;$', suspension, re.M | re.S).group())
            db.execute(sql('ops/universal-tournament/p07/20261216060000_prediction_registry_candidate.sql'))
        print(db.execute('show server_version').fetchone()[0],flush=True)
    if os.environ.get("P06_BROWSER_FIXTURE") == "true" or os.environ.get("P07_BROWSER_FIXTURE") == "true":
        browser = subprocess.run(["deno","run","--no-lock","--node-modules-dir=none","--allow-env","--allow-net",
                        "--allow-read",f"--allow-write={socket}",'tests/p07-browser-fixture.ts' if p07 else 'tests/p06-browser-fixture.ts'],cwd=root)
        if browser.returncode not in (0,-15):
            browser.check_returncode()
    else:
        subprocess.run(["deno", "test", "--no-lock", "--node-modules-dir=none", "--allow-env",
                    "--allow-net", f"--allow-read={socket}", f"--allow-write={socket}",
                    *([] if p07 else ["--unstable-sloppy-imports"]),
                    'tests/cm102-delivery-postgres.test.ts' if cm102 else 'tests/p08c3-legacy-mench.test.ts' if c3 else 'tests/p08c2-multi-game.test.ts' if c2 else 'tests/p07-postgres.test.ts' if p07 else 'tests/p06-publication-postgres.test.ts'], cwd=root, check=True)
finally:
    with psycopg.connect(dsn+'postgres',autocommit=True) as db:
        db.execute(f"drop database {database} with (force)")
        db.execute("drop role if exists p08_match_writer")
        if not p07:
            db.execute('drop role p08_ir_service')
