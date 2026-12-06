"""T2-06: re-running the loader skips every file, inserts 0 rows, table counts unchanged.

Precondition: a complete load (every S3 file already in the ledger with its current ETag).
Runs the real loader for all sources; with that precondition it writes nothing.
Run from the repo root:  python -m tests.integration.s3_to_postgres.check_rerun_loads_nothing_twice
"""

import tempfile
from pathlib import Path

from tests.integration.s3_to_postgres._common import log_lines, mark, pg_connect, run_loader


def counts():
    with pg_connect() as conn:
        return conn.execute("""SELECT (SELECT count(*) FROM bronze.fire_ems_raw),
                                      (SELECT count(*) FROM bronze.police_raw),
                                      (SELECT count(*) FROM bronze.loaded_files)""").fetchone()


def main():
    before = counts()
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "rerun.log"
        rc = run_loader("all", log)
        loaded = log_lines(log, "loaded")
        for line in log_lines(log, "summary"):
            print(line)
    after = counts()
    ok = rc == 0 and not loaded and before == after
    print(f"T2-06 exit={rc} loaded lines={len(loaded)} counts (fire, police, ledger) "
          f"before={before} after={after} -> {mark(ok)}")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
