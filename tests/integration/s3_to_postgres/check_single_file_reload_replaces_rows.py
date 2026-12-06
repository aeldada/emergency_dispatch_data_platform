"""T2-07 (CHANGES DATA): partial-load safety for one file.

Deletes ONE ledger row (only the ledger row, not the table rows), re-runs the loader for
that source and checks: that file reloads, its row count stays the same (no doubles),
all other files are skipped. Never run against a production database.

Run from the repo root:
  python -m tests.integration.s3_to_postgres.check_single_file_reload_replaces_rows                      # police, smallest file
  python -m tests.integration.s3_to_postgres.check_single_file_reload_replaces_rows --source fire_ems
  python -m tests.integration.s3_to_postgres.check_single_file_reload_replaces_rows --file police/backfill/undated/page_0001.json
"""

import argparse
import tempfile
from pathlib import Path

from tests.integration.s3_to_postgres._common import SOURCES, log_lines, mark, pg_connect, run_loader


def file_state(conn, table, source_file):
    led = conn.execute("SELECT row_count FROM bronze.loaded_files WHERE source_file=%s",
                       (source_file,)).fetchone()
    rows = conn.execute(f"SELECT count(*) FROM {table} WHERE source_file=%s", (source_file,)).fetchone()[0]
    total = conn.execute(f"SELECT count(*) FROM {table}").fetchone()[0]
    return (led[0] if led else None), rows, total


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--source", choices=SOURCES, default="police")
    p.add_argument("--file", help="source_file to reload (default: smallest file in the ledger)")
    args = p.parse_args()
    table = f"bronze.{args.source}_raw"

    with pg_connect() as conn:
        source_file = args.file or conn.execute(
            "SELECT source_file FROM bronze.loaded_files WHERE source=%s "
            "ORDER BY row_count, source_file LIMIT 1", (args.source,)).fetchone()[0]
        n_files = conn.execute("SELECT count(*) FROM bronze.loaded_files WHERE source=%s",
                               (args.source,)).fetchone()[0]
        before = file_state(conn, table, source_file)
        print(f"T2-07 file={source_file}")
        print(f"      before: ledger_rows={before[0]} table_rows={before[1]} table_total={before[2]}")
        conn.execute("DELETE FROM bronze.loaded_files WHERE source_file=%s", (source_file,))

    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "reload.log"
        rc = run_loader(args.source, log)
        loaded, skipped = log_lines(log, "loaded"), log_lines(log, "skipped")
        for line in loaded + log_lines(log, "summary"):
            print("      " + line)

    with pg_connect() as conn:
        after = file_state(conn, table, source_file)
    print(f"      after:  ledger_rows={after[0]} table_rows={after[1]} table_total={after[2]}")
    ok = (rc == 0 and len(loaded) == 1 and source_file in loaded[0]
          and len(skipped) == n_files - 1 and after == before)
    print(f"T2-07 reloaded={len(loaded)} skipped={len(skipped)}/{n_files - 1} -> {mark(ok)}")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
