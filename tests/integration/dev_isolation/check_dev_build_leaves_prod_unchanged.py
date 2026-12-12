"""Dev build leaves prod unchanged: before/after snapshot of every non-dev relation.

Read-only. Two commands:
  snapshot   saves one JSON file: every schema of the database, and for every table and
             view outside the dev_ schemas its oid, file node, kind, insert/update/delete
             counters, view definition (md5) and, for tables, count(*). Relations in dev_
             schemas are listed by name only (a dev build is expected to change them).
  compare    compares two snapshot files and lists every difference outside the dev_
             schemas: a changed field, a missing relation, a new relation or a new schema.
             Exit 0 = no difference, 1 = differences.

Safety:
  - every statement runs in a read-only session (default_transaction_read_only) with a
    statement timeout; the script never writes to the database;
  - snapshot refuses (exit 2, no file written) while a pipeline step is in progress:
    an ops.run_log row started in the last 2 hours without an end time. Airflow's own
    writes would otherwise show up as differences.

Proof run (outside 14:30-15:41 UTC, from the repo root of the worktree):
  python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged snapshot --label before
  bin/dbt.sh build                     # dev target
  python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged snapshot --label after
  python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged compare <before.json> <after.json>

Files go to dbt/target-host/isolation/ (git-ignored) unless --out is given. They hold no
credentials: names, ids, counters and row counts only.
"""

import argparse
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
DEFAULT_OUT = REPO_ROOT / "dbt" / "target-host" / "isolation"

DEV_PREFIX = "dev_"
SYSTEM_SCHEMAS = ("pg_catalog", "information_schema", "pg_toast")
STATEMENT_TIMEOUT = "600s"         # count(*) on the largest Bronze table takes well under this
RUN_IN_PROGRESS_WINDOW = "2 hours"
FIELDS = ("oid", "filenode", "kind", "n_tup_ins", "n_tup_upd", "n_tup_del", "viewdef_md5", "rows")

SESSION_SQL = (
    "set default_transaction_read_only = on",
    f"set statement_timeout = '{STATEMENT_TIMEOUT}'",
)

SCHEMAS_SQL = """
select nspname from pg_namespace
where nspname not in ('pg_catalog', 'information_schema', 'pg_toast')
  and nspname not like 'pg_temp_%' and nspname not like 'pg_toast_temp_%'
order by 1
"""

RELATIONS_SQL = """
select n.nspname, c.relname, c.oid::bigint, c.relfilenode::bigint, c.relkind::text,
       coalesce(s.n_tup_ins, 0), coalesce(s.n_tup_upd, 0), coalesce(s.n_tup_del, 0),
       case when c.relkind in ('v', 'm') then md5(pg_get_viewdef(c.oid)) end
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
left join pg_stat_all_tables s on s.relid = c.oid
where c.relkind in ('r', 'p', 'v', 'm')
  and n.nspname not in ('pg_catalog', 'information_schema', 'pg_toast')
  and n.nspname not like 'pg_temp_%' and n.nspname not like 'pg_toast_temp_%'
order by 1, 2
"""

RUN_IN_PROGRESS_SQL = f"""
select run_id, step, source, attempt, started_at_utc::text
from ops.run_log
where ended_at_utc is null and started_at_utc > now() - interval '{RUN_IN_PROGRESS_WINDOW}'
order by started_at_utc
"""


class RunInProgress(Exception):
    pass


def is_dev(schema):
    return schema.startswith(DEV_PREFIX)


def connect():
    """psycopg connection with PG_* from .env (values never printed)."""
    import psycopg
    from dotenv import load_dotenv

    load_dotenv(REPO_ROOT / ".env")
    return psycopg.connect(host=os.environ["PG_HOST"], port=os.environ["PG_PORT"],
                           user=os.environ["PG_USER"], password=os.environ["PG_PASSWORD"],
                           dbname=os.environ["PG_DATABASE"], autocommit=True)


def take_snapshot(conn):
    """Snapshot dict of the database behind conn. Raises RunInProgress before reading."""
    cur = conn.cursor()
    for statement in SESSION_SQL:
        cur.execute(statement)
    cur.execute(RUN_IN_PROGRESS_SQL)
    running = cur.fetchall()
    if running:
        raise RunInProgress(f"{len(running)} pipeline step(s) still running: {running}")

    cur.execute(SCHEMAS_SQL)
    schemas = [row[0] for row in cur.fetchall()]
    cur.execute(RELATIONS_SQL)
    relations, dev_relations = {}, []
    for schema, name, oid, filenode, kind, ins, upd, dele, viewdef_md5 in cur.fetchall():
        full = f"{schema}.{name}"
        if is_dev(schema):
            dev_relations.append(full)
            continue
        rows = None
        if kind in ("r", "p"):
            cur.execute(f'select count(*) from "{schema}"."{name}"')
            rows = cur.fetchone()[0]
        relations[full] = dict(oid=oid, filenode=filenode, kind=kind, n_tup_ins=ins,
                               n_tup_upd=upd, n_tup_del=dele, viewdef_md5=viewdef_md5, rows=rows)
    return {
        "taken_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "schemas": schemas,
        "relations": relations,
        "dev_relations": dev_relations,
    }


def compare(before, after):
    """Differences outside the dev_ schemas, one line each (empty list = unchanged)."""
    differences = []
    for schema in sorted(set(after["schemas"]) - set(before["schemas"])):
        if not is_dev(schema):
            differences.append(f"new schema {schema}")
    for schema in sorted(set(before["schemas"]) - set(after["schemas"])):
        if not is_dev(schema):
            differences.append(f"schema gone {schema}")
    b, a = before["relations"], after["relations"]
    for name in sorted(set(a) - set(b)):
        differences.append(f"new relation {name}")
    for name in sorted(set(b) - set(a)):
        differences.append(f"relation gone {name}")
    for name in sorted(set(a) & set(b)):
        for field in FIELDS:
            if b[name].get(field) != a[name].get(field):
                differences.append(f"{name}: {field} {b[name].get(field)} -> {a[name].get(field)}")
    return differences


def write_snapshot(snapshot, out_dir, label):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    path = out_dir / f"{stamp}_{label}.json"
    path.write_text(json.dumps(snapshot, indent=1, sort_keys=True))
    return path


def main(argv=None, connect_fn=connect):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    snap = sub.add_parser("snapshot")
    snap.add_argument("--label", required=True, help="e.g. before, after")
    snap.add_argument("--out", default=str(DEFAULT_OUT))
    comp = sub.add_parser("compare")
    comp.add_argument("before")
    comp.add_argument("after")
    args = parser.parse_args(argv)

    if args.command == "snapshot":
        conn = connect_fn()
        try:
            snapshot = take_snapshot(conn)
        except RunInProgress as exc:
            print(f"REFUSED: {exc}")
            return 2
        finally:
            conn.close()
        path = write_snapshot(snapshot, args.out, args.label)
        print(f"snapshot {path}: {len(snapshot['relations'])} relations outside dev_, "
              f"{len(snapshot['dev_relations'])} in dev_ schemas, {len(snapshot['schemas'])} schemas")
        return 0

    before = json.loads(Path(args.before).read_text())
    after = json.loads(Path(args.after).read_text())
    differences = compare(before, after)
    new_dev = sorted(set(after["dev_relations"]) - set(before["dev_relations"]))
    print(f"compared {len(after['relations'])} relations outside dev_ "
          f"({before['taken_at_utc']} -> {after['taken_at_utc']})")
    print(f"new relations in dev_ schemas (allowed): {len(new_dev)} {new_dev}")
    for line in differences:
        print(f"DIFFERENCE {line}")
    print("PASS no difference outside dev_ schemas" if not differences
          else f"FAIL {len(differences)} difference(s) outside dev_ schemas")
    return 1 if differences else 0


if __name__ == "__main__":
    sys.exit(main())
