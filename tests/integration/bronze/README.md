# Stage 2 integration checks: S3 Bronze → local Postgres `bronze`

These scripts check the loader `src/localwarehouse/load_s3_to_postgres.py` against the real
S3 bucket and the local Postgres container `dispatch_pg`. They are **not** unit tests:
the file names start with `t2_` (not `test_`), so a plain `pytest` run does not collect them.

## Prerequisites

- Run from the repo root with the project venv (`.venv/bin/python`).
- `dispatch_pg` is running (`docker compose up -d`), port 5433.
- `.env` has `PG_*` and the ingestion user's `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`.
  The scripts read them only through `load_config()` / `load_dotenv()` and never print them.
- A complete load has been run: `python -m src.localwarehouse.load_s3_to_postgres`.

## Tests

| ID | Script | Checks | Changes data? |
|----|--------|--------|---------------|
| T2-01 | `t2_readonly_checks.py` | Login over TCP on `PG_HOST:PG_PORT` with `PG_PASSWORD` works, and a wrong password is rejected, so the password is really checked (Stage 1 finding 4). | No |
| T2-02 | `t2_readonly_checks.py` | Ledger file count per source = number of `.json` objects under `raw/<source>/` in S3. | No |
| T2-03 | `t2_readonly_checks.py` | `sum(loaded_files.row_count)` per source = `count(*)` in `bronze.<source>_raw`. | No |
| T2-04 | `t2_readonly_checks.py` | Backfill rows (`source_file like '%/backfill/%'`) = server count: fire_ems 7,507,522; police 8,035,041. Also prints rows per part (backfill months / undated / daily runs). | No |
| T2-05 | `t2_readonly_checks.py` | Rows per file in the ledger = `rows` in the S3 manifests (`manifests/<source>/…`), for every file. Lists mismatches and conflicting manifest lines. | No |
| T2-06 | `t2_06_rerun_skips.py` | Re-running the loader (all sources) skips every file, loads 0, and table and ledger counts are unchanged. | Runs the loader; writes nothing if the load is complete |
| T2-07 | `t2_07_single_file_reload.py` | Deletes one ledger row (default: smallest police file), re-runs the loader for that source: that file reloads with the same row count (no doubles), all others are skipped. | **Yes** |
| T2-08 | `t2_readonly_checks.py` | No NULL `record`, no NULL `source_file`; `file_row` is 1..n with no gaps per file. | No |
| T2-09 | `t2_readonly_checks.py` | Prints the JSON keys (no values) of one sample record per table. | No |
| T2-11 | `t2_11_partial_run.py` | Interrupts the loader (SIGINT) after N loaded files, then checks: new ledger rows = loaded lines (±1 in flight); each ledger file's `row_count` = its table rows, with no table rows lacking a ledger row; a re-run skips those files and loads the rest. | **Yes** |

T2-10 was never defined.

## How to run

```bash
# read-only: T2-01..T2-05, T2-08, T2-09
.venv/bin/python -m tests.integration.bronze.t2_readonly_checks

# T2-06: re-run must skip everything (needs a complete load)
.venv/bin/python -m tests.integration.bronze.t2_06_rerun_skips

# T2-07 (changes data): reload one file
.venv/bin/python -m tests.integration.bronze.t2_07_single_file_reload [--source police] [--file <source_file>]

# T2-11 (changes data): needs a source with more than --after files NOT yet in the ledger
.venv/bin/python -m tests.integration.bronze.t2_11_partial_run --source fire_ems --after 5
```

Each script prints PASS/FAIL per check and exits 0 if all pass and 1 if any fail.
T2-11 exits 2 (without changing anything) if its precondition is not met.

## Data-changing tests: never on a production database

- **T2-07** deletes a ledger row in `bronze.loaded_files` and reloads that file
  (delete + COPY in `bronze.<source>_raw`).
- **T2-11** starts and interrupts a real load, then re-runs it to completion. To run it,
  the source must be partly unloaded, e.g. on a fresh local database.

Run both only on the local `dispatch_pg` container.

Why T2-11 starts the loader from Python: a process started as a shell background job
(`cmd &`) inherits SIGINT as *ignored*, so `kill -INT` would not stop it. The script
restores the default SIGINT handler in the child.
