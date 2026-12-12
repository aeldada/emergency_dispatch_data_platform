# Dev build leaves prod unchanged

`check_dev_build_leaves_prod_unchanged.py` proves that a dev build (`bin/dbt.sh build`, target dev)
writes only to the `dev_` schemas. It is **not** a unit test: the file name starts with `check_`,
so a plain `pytest` run does not collect it. The parse checks and the compare logic are unit
tests: `tests/test_dbt_target_isolation.py` and `tests/test_dev_isolation_compare.py`.

## What it does

- `snapshot --label <name>`: one JSON file with every schema, and for every table and view
  outside the `dev_` schemas its oid, file node, kind, insert/update/delete counters, view
  definition md5 and (tables) `count(*)`. `dev_` relations are listed by name only.
- `compare <before.json> <after.json>`: lists every difference outside the `dev_` schemas
  (changed field, relation or schema gone, new relation, new schema). Exit 0 = none, 1 = differences.

## Safety

- Read only: the session runs with `default_transaction_read_only = on` and a statement timeout.
- `snapshot` refuses (exit 2, no file) while a pipeline step is in progress: an `ops.run_log`
  row started in the last 2 hours without an end time.
- Run outside the daily pipeline window (14:30-15:41 UTC): Airflow's writes to `ops` would
  show up as differences.
- Connection values come from `.env` (`PG_*`) and are never printed.

## Proof run (repo root of the worktree, project venv)

```bash
python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged snapshot --label before
bin/dbt.sh build                       # dev target, about 22 minutes
python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged snapshot --label after
python -m tests.integration.dev_isolation.check_dev_build_leaves_prod_unchanged compare \
    dbt/target-host/isolation/<time>_before.json dbt/target-host/isolation/<time>_after.json
```

Snapshot files: `dbt/target-host/isolation/<UTC time>_<label>.json` (git-ignored, local only;
`--out <dir>` to change). They contain names, ids, counters and row counts, no credentials.
