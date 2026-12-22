# Testing and validation

Emergency Dispatch Data Platform · checked against the test code (14 December 2026)

## 1. Approach

- **Profile first, then build.** Every transformation exists because of a problem measured in the real data.
- **Test in layers.** Source checks, unit tests, data quality tests, integration checks and analytical checks each catch different problems.
- **Fix the pass rule before the test runs.** A pass/fail rule is written down first and not changed after seeing the result; comparison tests only report, and the owner decides.
- **Label every statement** as measured, documented or not verified.

## 2. Data profiling before development

| What was checked | Result |
|---|---|
| Full download of both SF datasets (about 15.5 million rows) | Row counts reconciled with the source for both datasets; local processing proven feasible (full load about 2.6 minutes, heaviest transform about 8 seconds) |
| Which column marks changed records | `data_loaded_at` marks reloaded rows; `data_as_of` does not. Chosen as the incremental column for that reason |
| Uniqueness of the keys | `rowid` (fire/EMS) and `cad_number` (police): 0 duplicates |
| Paging on the real API | Server count equals rows received; 0 duplicate keys across pages |
| Time zone of the load timestamp | `data_loaded_at` is San Francisco local time without a zone marker (measured offset +8 hours in winter); the watermark keeps it unconverted |
| Shared call numbers between fire and police | 0 matches in a test quarter, so records are not linked; both are compared through shared dimensions |
| Area names | All 42 names spelled identically in both sources, so one area dimension serves both |

## 3. The test layers

| Layer | Where it runs | What it checks |
|---|---|---|
| Source contract | Every ingest run | Expected columns per source (`expected_columns` in the config). A missing key column stops the page before it is stored; other column changes are logged as warnings. Data types are not checked |
| Unit tests | `pytest`, 11 test files, no network | Config loading, the API client (retries, errors, paging), schema check, weather ingest, run log, step metrics, DAG structure, status timeouts, dashboard questions, dev/prod target isolation |
| Data quality tests | dbt, after every build | Generic tests (unique, not null, accepted values, relationships), 155 named singular tests, dbt unit tests, and enforced contracts on Gold, mart and ops models |
| Integration checks | `tests/integration/`, against real S3 and Postgres | The loader skips unchanged files and replaces the rows of changed files; a dev build leaves production unchanged |
| Analytical checks | dbt tests and on-demand analyses | Weather class hours compared with the measured study; outlook accuracy tracked per lead day |

## 4. Data quality dimensions, with examples

| Dimension | Example checks |
|---|---|
| **Validity** | IDs must be exactly 9 digits; a file footer was once loaded as a police call, so this check runs on every row before anything else. Accepted values for priorities and battalions. Impossible time orders (for example on scene before received) are quarantined with a reason |
| **Uniqueness** | Keys unique and not null in Silver; newest version wins with a fixed tie-break; tests such as `fire_ems_unit_keeps_newest_version` |
| **Completeness** | Row counts carried from layer to layer (`fct_police_call_row_count_matches_silver`, `fire_ems_unit_row_count_matches_bronze`); `dim_time` has no gaps and covers every call hour; coverage shown per response-time metric (how many calls have both times) |
| **Consistency** | Call-level fields are equal across all units of a call; every fact's service exists in `dim_service`; every area is in the area seed |
| **Timeliness** | Freshness limits per source in the pipeline status (48 hours for SF data, 26 hours for weather) |
| **Correct time handling** | UTC offset is always 7 or 8 hours; each year has exactly one repeated autumn hour; day lengths of 23 and 25 hours on clock-change days |
| **Privacy** | Tests fail the build if police notes, addresses or intersection columns reach Silver |
| **Raw integrity** | A SHA-256 checksum per raw file in the manifest |

## 5. Validation evidence

| Evidence | Result | Date |
|---|---|---|
| Production run with all dbt models and tests | 476 dbt nodes, all passed | 10 December 2026 (latest recorded) |
| Police Bronze vs load log | All 265 files: rows per file and load time match the load log; 8,197,664 rows on both sides | 14 December 2026 |
| Quarantine | One row per record per broken rule, with the original JSON; tests check that quarantined bad-ID records are not in Silver | Rebuilt every run |
| Dev/prod isolation | A dev build does not change production schemas (before/after comparison) | Recorded test |

## 6. What is not verified (known gaps)

- **Backfill completeness is not checked automatically.** A one-time manual count matched in November; an automated reconciliation (source count vs manifests vs Bronze, per month) is planned.
- **The source schema check covers columns, not data types.**
- **Upstream deletions are not detected.** The source gives no deletion signal.
- **Corrections later than the two-day overlap** are not fetched if the source does not move their load timestamp.
- **Durations of 0 seconds** are excluded from medians, but whether they are real responses is not verified.

## 7. How to run the tests

```bash
pytest                                         # unit tests, no network
bin/dbt.sh build                               # models and tests into the dev schemas
bin/dbt.sh test --target prod                  # tests against production
docker compose exec airflow-scheduler python /opt/dispatch/tests/test_dispatch_pipeline_dag.py   # DAG tests
```

The integration checks under `tests/integration/` use real S3 and Postgres; their file names start with `check_`, so a plain `pytest` run does not collect them. See the README in that folder.
