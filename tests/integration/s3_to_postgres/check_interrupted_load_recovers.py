"""T2-11 (CHANGES DATA): partial-run safety (interrupt mid-load).

Starts the loader for one source, sends SIGINT after N files are logged as "loaded",
then checks:
  - new ledger rows for the source = "loaded" lines before the interrupt (± the one in flight)
  - every ledger file's row_count = its count(*) in the table (no half files),
    and no table rows without a ledger row
  - re-run: the files loaded before the interrupt are skipped, the rest load.
The re-run completes the load of that source. Never run against a production database.

Precondition: the source still has files that are NOT in the ledger (e.g. an empty or
partly loaded table); otherwise there is nothing to interrupt and the test stops.

The loader is started from Python with SIGINT restored to the default handler: a child
started as a shell background job (`cmd &`) inherits SIGINT as *ignored* and would not stop.

Run from the repo root:
  python -m tests.integration.s3_to_postgres.check_interrupted_load_recovers --source fire_ems --after 5
"""

import argparse
import signal
import subprocess
import tempfile
import time
from pathlib import Path

from tests.integration.s3_to_postgres._common import (
    LOADER, REPO_ROOT, SOURCES, log_lines, mark, pg_connect, run_loader, s3_client, s3_keys,
)


def ledger_files(conn, source):
    return {r[0] for r in conn.execute(
        "SELECT source_file FROM bronze.loaded_files WHERE source=%s", (source,)).fetchall()}


def consistency(conn, source):
    """(files where ledger row_count != table rows, table files without a ledger row)."""
    t = f"bronze.{source}_raw"
    bad = conn.execute(f"""
        SELECT count(*) FROM bronze.loaded_files l
        LEFT JOIN (SELECT source_file, count(*) n FROM {t} GROUP BY 1) c USING (source_file)
        WHERE l.source=%s AND l.row_count <> coalesce(c.n, 0)""", (source,)).fetchone()[0]
    orphans = conn.execute(f"""
        SELECT count(*) FROM (SELECT DISTINCT source_file FROM {t}) s
        WHERE source_file NOT IN (SELECT source_file FROM bronze.loaded_files)""").fetchone()[0]
    return bad, orphans


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--source", choices=SOURCES, required=True)
    p.add_argument("--after", type=int, default=5, help="send SIGINT after this many loaded files")
    args = p.parse_args()

    s3, bucket = s3_client()
    n_s3 = len(s3_keys(s3, bucket, f"raw/{args.source}/", ".json"))
    with pg_connect() as conn:
        before = ledger_files(conn, args.source)
    if n_s3 - len(before) <= args.after:
        print(f"T2-11 precondition not met: {n_s3} S3 files, {len(before)} already in the ledger; "
              f"need more than {args.after} unloaded files. Nothing changed.")
        raise SystemExit(2)

    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "interrupted_run1.log"
        with open(log, "w") as f:
            proc = subprocess.Popen(
                [*LOADER, "--source", args.source], cwd=REPO_ROOT, stdout=f, stderr=subprocess.STDOUT,
                preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
            while proc.poll() is None and len(log_lines(log, "loaded")) < args.after:
                time.sleep(0.2)
            sent_at = len(log_lines(log, "loaded"))
            proc.send_signal(signal.SIGINT)
            rc1 = proc.wait()
        loaded1 = [line.split(" loaded ")[1].split(" rows=")[0] for line in log_lines(log, "loaded")]
        interrupted = any("KeyboardInterrupt" in line for line in open(log))
    print(f"T2-11 run 1: SIGINT after {sent_at} loaded lines; exit={rc1} KeyboardInterrupt={interrupted} "
          f"loaded lines in log={len(loaded1)}")

    with pg_connect() as conn:
        new = ledger_files(conn, args.source) - before
        bad, orphans = consistency(conn, args.source)
    ledger_ok = abs(len(new) - len(loaded1)) <= 1 and set(loaded1) <= new
    print(f"      new ledger rows={len(new)} (loaded lines {len(loaded1)}, ±1 allowed) -> {mark(ledger_ok)}")
    print(f"      files with row_count != table rows={bad}, table files without ledger row={orphans} "
          f"-> {mark(bad == 0 and orphans == 0)}")

    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "interrupted_run2.log"
        rc2 = run_loader(args.source, log)
        skipped2 = {line.split(" skipped ")[1].split(" (")[0] for line in log_lines(log, "skipped")}
        loaded2 = log_lines(log, "loaded")
        for line in log_lines(log, "summary"):
            print("      " + line)
    rerun_ok = rc2 == 0 and new <= skipped2 and len(loaded2) == n_s3 - len(before) - len(new)
    print(f"      run 2: exit={rc2} interrupted-run files skipped={len(new & skipped2)}/{len(new)} "
          f"loaded={len(loaded2)} -> {mark(rerun_ok)}")

    ok = interrupted and ledger_ok and bad == 0 and orphans == 0 and rerun_ok
    print(f"T2-11 -> {mark(ok)}")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
