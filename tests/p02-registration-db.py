"""Start an isolated PostgreSQL 17 cluster and exercise the P02 review candidate."""
from copy import deepcopy
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import psycopg
from psycopg.types.json import Jsonb

ROOT = Path(__file__).resolve().parents[1]
CANDIDATE = "ops/universal-tournament/p02/20261216010000_tournament_registration_candidate.sql"
SETTINGS = '{"progression":"knockout_only","capacity_unit":"players","reserve_enabled":true}'
RULES = ('{"schema_version":1,"rules_revision":1,"game_code":"backgammon","format":"knockout_only",'
         '"capacity_unit":"players","seeding":"random","knockout":{"third_place":true,"allow_bye":true,"score":{"min":0,"max":7,"winner_min":5,"loser_max":4,"allow_draw":false,"winner_method":"score","no_show":"manual_review"},"stage_scores":{}}}')


def sql(path):
    return re.sub(r"^\\set .*\n", "", (ROOT / path).read_text(), flags=re.M)


def check_concurrency(dsn, database):
    database.execute("""
      insert into public.tournaments(id,game_type,status,capacity,platform_settings)
        values(fi(101),'backgammon','draft',1,%s::jsonb);
    """, (SETTINGS,))
    database.execute("""
      insert into public.plato_land_league_series values (fi(110),'official_backgammon',10,'planned',null,null);
      select set_config('fixture.uid',fi(90)::text,false),set_config('fixture.role','owner',false);
    """)
    database.execute("select public.p02_activate_registration(fi(101),fi(110),%s::jsonb)", (RULES,))
    database.execute("update public.tournaments set status='published',registration_open=true where id=fi(101)")

    def sign_up(connection, n, player):
        connection.execute("select set_config('fixture.uid',fi(%s)::text,true)", (n,))
        connection.execute("""
          insert into public.registrations(id,tournament_id,player_id,plato_id,registration_type)
          values(fi(%s),fi(101),fi(%s),%s,'individual')
        """, (n + 10, n, player))
        connection.execute("insert into public.registration_members values(fi(%s),fi(101),%s,true)", (n + 10, player))

    with psycopg.connect(dsn) as first, psycopg.connect(dsn) as second:
        sign_up(first, 121, "ConcurrentA")
        try:
            sign_up(second, 122, "ConcurrentB")
        except psycopg.errors.LockNotAvailable:
            second.rollback()
        else:
            raise AssertionError("Concurrent writer bypassed the tournament lock")
        first.commit()
        sign_up(second, 122, "ConcurrentB")
        second.commit()
    assert database.execute("""
      select count(*) filter (where not is_reserve), count(*) filter (where is_reserve)
      from public.registrations where tournament_id=fi(101)
    """).fetchone() == (1, 1)


def check_rule_parity(db):
    fixtures = json.loads((ROOT / "tests/p02-rules-cases.json").read_text())
    def valid(rules):
        return db.execute("select private.p02_rules_valid(%s)", (Jsonb(rules),)).fetchone()[0]

    assert valid(fixtures["base"])
    for case in fixtures["cases"]:
        candidate = deepcopy(fixtures["base"])
        parent = candidate
        for key in case["path"][:-1]:
            parent = parent[key]
        parent[case["path"][-1]] = case["value"]
        assert valid(candidate) == case["valid"], case


def main():
    binaries = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="p02-pg-") as directory:
        data = Path(directory) / "data"
        ctl = [str(binaries / "pg_ctl"), "-D", str(data)]
        subprocess.run([binaries / "initdb", "-D", data, "-A", "trust",
                        "--no-locale", "--encoding=UTF8", "--no-sync"], check=True, stdout=subprocess.DEVNULL)
        subprocess.run([*ctl, "-l", f"{directory}/server.log",
                        "-o", f"-c listen_addresses='' -k {directory}", "start"], check=True)
        try:
            dsn = f"host={directory} dbname=postgres"
            with psycopg.connect(dsn, autocommit=True) as db:
                version = db.execute("show server_version").fetchone()[0]
                assert version.startswith("17."), version
                db.execute(sql("tests/p02-registration-bootstrap.sql"))
                db.execute("create table public.matches(tournament_id uuid); create table public.tournament_results(tournament_id uuid)")
                legacy = sql("supabase/migrations/20261211163330_tournament_lifecycle_registration_guards.sql")
                reserve = re.search(
                    r"^CREATE OR REPLACE FUNCTION private.assign_registration_reserve\(\).*?^\$function\$;",
                    legacy, re.M | re.S,
                )
                assert reserve is not None
                db.execute(reserve.group())
                db.execute("create trigger registrations_assign_reserve before insert on public.registrations "
                           "for each row execute function private.assign_registration_reserve()")
                scoped = sql("supabase/migrations/20261101003738_add_scoped_tournament_manager_section_permissions.sql")
                review = re.search(
                    r"^create or replace function public.review_tournament_registration\(.*?^\$function\$;",
                    scoped, re.M | re.S,
                )
                assert review is not None
                db.execute(review.group())
                db.execute(sql(CANDIDATE))
                check_rule_parity(db)
                db.execute(sql("tests/p02-registration-integration.sql"))
                check_concurrency(dsn, db)
                print(f"PASS PostgreSQL {version}: integration and two-session capacity")
        finally:
            subprocess.run([*ctl, "-m", "fast", "stop"], check=True)


if __name__ == "__main__":
    main()
