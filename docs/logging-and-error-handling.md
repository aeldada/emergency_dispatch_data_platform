# Logging and error handling

Emergency Dispatch Data Platform · checked against the DAG, the ingestion code, the loader and the ops models (14 December 2026)

## 1. Principles

- **Every step can fail and be rerun safely.** No step leaves half-written state that a rerun cannot repair.
- **Failures are visible, never hidden.** A failed or degraded run is recorded in the run log and judged by the pipeline status views.
- **Optional sources never stop the core.** Weather can fail; fire/EMS and police data still load and build.
- **Logs contain facts, never secrets.**

## 2. The daily run and its dependencies

```
Core, must succeed:
  ingest_fire_ems ─┐
  ingest_police   ─┼──────────────────────► load_to_postgres → dbt_bronze_checks → dbt_build
                   │                              ▲
Add-on, may fail:  │                              │ done, success or failure
  ingest_weather_history  ─┬─► weather_gate ──────┘
  ingest_weather_forecast ─┤
                           └─► check_weather_ingest  (only if a weather ingest failed)
```

- All four ingest tasks run in parallel.
- `load_to_postgres` needs both core ingests to succeed (Airflow's default rule).
- `weather_gate` is an empty task with trigger rule `all_done`: it finishes once both weather ingests have finished, whatever their result, so weather never blocks the load.
- `check_weather_ingest` has trigger rule `one_failed`: it is skipped normally. When a weather ingest failed, it fails on purpose, so the Airflow run is marked failed and the failure stays visible, after the core has loaded.
- Schedule `30 14 * * *` (14:30 UTC), one run at a time (`max_active_runs=1`), no catch-up runs (`catchup=False`).

## 3. Error handling by step

| Step | What can go wrong | What happens | Why a rerun is safe |
|---|---|---|---|
| API requests | Network error, timeout, rate limit, server error | Retried in Python with growing waits (2, 4, 8 … seconds, up to 120), 6 retries, 300-second timeout. An invalid token (HTTP 403) or any other client error stops at once, because retrying cannot help | Only the failed request is repeated, not the whole download |
| Ingest task | Retries exhausted, laptop asleep, source unreachable | Airflow retries the task once after 2 minutes; each step has its own timeout | The watermark is written only after all files and the manifest are in S3, so the next run re-reads from the old watermark minus 2 days |
| Schema check (inside ingest) | Source columns change | A missing key column stops that page before it is written: no file, no manifest, no watermark move. A missing or new non-key column is logged as a warning. Data types are not checked | Nothing partial is stored |
| Historical backfill | Interrupted mid-way | Progress is saved per finished month; a rerun resumes at the next unfinished month; the watermark is written only when the whole history is loaded | Each month's files have fixed names, so a rerun overwrites them (old versions kept by S3 versioning) |
| Load | Database error during one file | That file's transaction rolls back (deleting old rows, copying new rows and updating the load log happen in one transaction) | The load log stores each file's S3 ETag: unchanged files are skipped, changed files are replaced, never added twice |
| dbt build | A model or test fails | The run fails and the dbt results name the failing model or test | Silver to marts are rebuilt from Bronze; newest-version-wins gives the same result for the same input |
| Weather ingest | Weather API down | Core continues; the run is marked failed by `check_weather_ingest` | Missed hours are re-read from the weather watermark on the next successful run |
| Whole run | Runs too long | Run timeout 3 hours; step timeouts from 5 minutes (gate, check) to 60 minutes (dbt build) | — |

A run log write that fails never fails the task: it logs one error line and continues, so a monitoring problem cannot stop the pipeline.

## 4. What is logged

**Structured JSON log lines** from the Python steps (for example a `schema_warning` event), with no secrets in them.

**The run log, `ops.run_log`**, one row per run × step × source × attempt:

| Written by | Columns |
|---|---|
| Airflow callbacks | status, start, end, duration, error message (cut to 500 characters) |
| Pipeline steps | rows in, rows out, rows rejected, watermark before and after, API calls, source run ID, schema warnings |

Every write is an upsert on the key, so the order of writers does not matter; rows are never deleted.

**dbt results, `ops.dbt_node_result`**: one row per model, seed and test in each dbt call, collected from `run_results.json`.

**Row counts per run, `ops.pipeline_run_row_count`**: rows per table per run, from raw files to marts.

## 5. How a run's status is judged

`ops.pipeline_run_status` judges each run; `ops.pipeline_status` gives one overall status; `ops.pipeline_health` gives the detailed checks. In order of priority:

| Status | When |
|---|---|
| failed | a core step failed; a task stayed running past its timeout; a retry never finished; a dbt model or test failed |
| running | the latest run is still within its step timeouts |
| warning | a weather step failed or timed out; dbt test warnings; schema warnings; a run older than 3 hours without a dbt build; an earlier run in the last 24 hours failed; a source's newest load is older than its freshness limit (48 hours for fire/EMS and police, 26 hours for weather) |
| ok | none of the above. A success after a retry counts as ok; retries are counted |

Note the two views of a weather failure: Airflow marks the run failed, so it gets noticed, while `ops.pipeline_status` shows a warning, because the core data is complete and fresh.

## 6. Where to look

| Question | Where |
|---|---|
| Did today's run work? | `select * from ops.pipeline_status` (one row) |
| Which step failed and why? | Airflow UI (http://localhost:8081), task log; or `ops.run_log` for that run |
| Which dbt model or test failed? | `ops.dbt_node_result` |
| How many rows did each layer get? | `ops.pipeline_run_row_count` |
| Did the source schema change? | `ops.run_log.schema_warnings` |

The Metabase dashboard covers the business questions; a pipeline health page is not on it yet. What to do in each case is in `docs/runbook.md`.
