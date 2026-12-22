# Runbook and troubleshooting

Emergency Dispatch Data Platform · for the person operating the pipeline. Commands run from the repository root.

## 1. Daily check (2 minutes)

1. Check the overall status:
   ```bash
   docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select * from ops.pipeline_status"'
   ```
   The view `ops.pipeline_health` gives the detailed health checks. (The Metabase dashboard has no pipeline health page yet; the ops views are the source.)
2. **ok**: nothing to do. **warning** or **failed**: find the case below.

The run starts daily at 14:30 UTC (15:30 Berlin in winter) and takes roughly half an hour.

## 2. Common cases

### The run failed because of weather
**Symptom:** Airflow shows the run failed; `check_weather_ingest` is red; the core tasks are green. `ops.pipeline_status` shows a warning.
**Meaning:** the core data loaded and built; only new weather data is missing.
**Action:** usually none. The next successful run re-reads the missed hours from the weather watermark. If it fails several days in a row, check the Open-Meteo service and the log of the failed weather task.

### A core ingest failed
**Symptom:** `ingest_fire_ems` or `ingest_police` is red; nothing was loaded.
**Action:**
1. Read the task log in Airflow (http://localhost:8081).
2. HTTP 403 means the SODA app token is invalid: renew it and update `.env`.
3. A timeout or network error: rerun the task or wait for the next run. The watermark did not move, so nothing is lost.

### A schema warning appeared
**Symptom:** `ops.pipeline_status` shows a warning; `ops.run_log.schema_warnings` is filled.
**Meaning:** the source added or dropped a non-key column. The data was still loaded.
**Action:** compare the warning with `expected_columns` in `config/config.yaml`. If the change is real and harmless, update the config. If a key column is missing, that page was not stored at all and the ingest task fails: check the source before rerunning.

### The dbt build failed
**Symptom:** `dbt_build` or `dbt_bronze_checks` is red.
**Action:**
1. Find the failing node:
   ```sql
   select * from ops.dbt_node_result
   where status in ('fail', 'error', 'runtime error', 'warn')
   order by run_id desc;
   ```
2. A failing test usually means new source data broke a rule: inspect the rows the test names and decide whether the rule or the data is wrong. Record the decision.
3. After the fix, rerun `dbt_build` from Airflow. The rebuild starts from Bronze, so a rerun is safe.

### The laptop was asleep or off at 14:30 UTC
**Meaning:** the run did not start, or a task was killed. There is no automatic catch-up.
**Action:** trigger the DAG by hand in Airflow, or wait for the next day. The watermark re-reads the missed days automatically. A task killed from outside is judged failed by the timeout rule.

### Data looks stale
**Symptom:** freshness warning (fire/EMS or police older than 48 hours, weather older than 26 hours).
**Action:** check whether the last runs succeeded. If they did, the source portal may not have published: check the dataset's last update on data.sf.gov.

## 3. Rerun, reload and rebuild

| Goal | How |
|---|---|
| Rerun a failed run | Airflow UI: clear the failed task, or trigger the DAG |
| Rebuild all dbt layers | `bin/dbt.sh build --target prod` (only on purpose; the DAG normally does this) |
| Reload one S3 file into Postgres | The loader reloads a file automatically when its S3 ETag changes |
| Re-run the historical backfill | Ingestion runs in backfill mode when a source has no watermark in S3 `state/`. A full backfill takes hours; plan it, and check the backfill progress file in `state/` first (not tested since the first load) |

## 4. Things never to do

- Never run `docker compose down -v` or prune Docker volumes: the warehouse, Airflow and Metabase data live in external volumes that are reused by name.
- Never commit `.env` or print its values.
- Never run dbt with `--target prod` by hand unless you mean to change what the dashboard shows.
- Never use `--full-refresh` on the ops history tables without checking first: they are built to keep history, and a mistake there loses data that cannot be rebuilt.

## 5. Useful commands

```bash
docker compose ps -a                       # all services healthy; airflow-init exited (0)
docker compose logs -f airflow-scheduler   # scheduler log
bin/dbt.sh build                           # build into the dev schemas
bin/dbt.sh test --target prod              # run all tests against production
pytest                                     # unit tests, no network
```
