# Key technical decisions and known limitations

Emergency Dispatch Data Platform · 14 December 2026. Each decision lists why it was taken and what was considered instead. The two largest decisions are described in full in `docs/adr/`.

## 1. Scope and product

| Decision | Why | Considered instead |
|---|---|---|
| Dispatch data is the core; weather is an added layer | Planners staff from expected calls; weather explains changes in that demand | Weather alerts as the core (the original idea) |
| Daily batch with a 7-day outlook | The source publishes once a day; planners look a week ahead | Live rain alerts (dropped); streaming (designed only) |
| Shared analysis from 2015 | Police history starts in 2015 | Fire/EMS from 2000 is kept in raw data only |
| Police demand = calls from the public (plus outreach-centre calls); officer-initiated calls are a separate measure | 38 % of police calls are officer-initiated; nobody called and nobody waited | Counting all police calls |
| Response time as two metrics: call to arrival, and dispatch to arrival; median and 90th percentile | One metric for callers' waiting time, one for unit response; the mean is pulled up by long durations | One metric only; the mean |
| Locations at neighbourhood level only; outputs aggregated, never single incidents | The publisher masks locations; single incidents risk re-identification | Finer locations |

## 2. Ingestion

| Decision | Why | Considered instead |
|---|---|---|
| Incremental load on `data_loaded_at` | Tested: it marks reloaded and corrected rows; `data_as_of` does not | Call date (misses reloads); full daily reload (15.5 million rows per run) |
| Two-day overlap window, set in config | Protects against batches in progress, large batches sharing one timestamp and failures around the watermark. A safety margin, not a measured value | Strict "newer than" (can miss rows); 30 days (30 times more re-reads) |
| Watermark kept in San Francisco local time, as the API returns it | Converting to UTC needs the daylight-saving rule on every run; a mistake would shift the window by 7–8 hours, hidden by the overlap | Converting to UTC |
| Watermark written only after all files and the manifest are in S3 | A crash can only cause a re-read, never a gap | Moving the watermark first |
| One watermark file per source in S3 (versioned) | Sources stay independent; ingestion needs only S3 access; history of every watermark | A database table (ingestion would depend on the warehouse) |
| Backfill month by month on the call date, resumable, plus one query for undated rows | Deep paging is slow; a failure resumes at the next month; undated rows must reach quarantine instead of vanishing | One big query; an artificial starting watermark |
| Retries at two levels: per request in Python (6 retries, waits 2–120 s), per task in Airflow (1 retry after 2 minutes) | A network blip costs one request; longer outages are covered by Airflow; an invalid token stops at once | Airflow retries only |
| Raw JSON written as parsed rows; manifest with a SHA-256 checksum per file | Same content for every later layer; the manifest proves what was stored | Byte-exact raw files (possible later) |

## 3. Storage and transformation

| Decision | Why | Considered instead |
|---|---|---|
| ELT with dbt | Raw data stays reprocessable; rules are tested SQL | Cleaning during ingestion |
| S3 as raw history (versioned); local Postgres as the warehouse first | Built locally first on the coach's suggestion; the same dbt project can switch to Snowflake | Snowflake first (paused, not dropped); a lakehouse on S3 |
| Newest version wins in Silver; raw and Bronze keep every version | Bronze stays a faithful copy; Silver can always be rebuilt | Merging in Bronze |
| One fire/EMS row per call from the first dispatched unit, deterministic tie-break | The source has one row per unit; counting rows would count calls several times | First arriving unit |
| Star schema with shared dimensions; one small dimension per weather factor | One definition of time, area and service for both departments; new weather factors slot in without changes | One big table; one combined weather dimension |
| Quarantine bad records with a reason; never drop silently | Problems stay visible and countable | Dropping invalid rows |
| Full rebuild of Silver to marts every run | Ingestion is already incremental; about 16 million rows build in about half an hour; always correct when the source corrects old rows | Incremental Silver models (future work) |
| Incremental history tables in ops | Past forecasts and runs cannot be rebuilt from the source | Rebuilding them (would lose history) |
| Outlook = level × weekday factor × holiday factor × hourly share; outage days left out | Simple, explainable, accuracy measured per lead day | Plain 52-week average (kept as comparison) |
| Weather-adjusted outlook shown as experimental | The backtest showed less under-prediction but no gain in accuracy | Making it the headline |
| Evaluations and backtests run on demand as dbt analyses, not in the daily build | They answer one question at one time; daily they only add build time | A backtest mart rebuilt daily |

## 4. Operations and security

| Decision | Why | Considered instead |
|---|---|---|
| Airflow, one DAG, 14:30 UTC, one run at a time, no catch-up | The source has published by then; missed days are re-read from the watermark | Catch-up runs |
| Weather gate: weather may fail without blocking the core; the run is still marked failed | Core data is never held back by an add-on; failures stay visible | Weather in the core path |
| Run log with one row per step, source and attempt | Per-source freshness and per-step counts | One row per run |
| Least privilege per component: ingestion user limited to its own S3 prefixes without delete; read-only dashboard login on marts and ops | Only the pipeline writes; users see aggregated marts only | Shared credentials |
| Secrets in one git-ignored `.env` file, passed to the containers by Compose; `.env.example` lists the names | No secrets in Git, logs or images | Secrets in the config file |
| Dashboard in Metabase, rebuilt from files by a script | Business logic stays in dbt; dashboards reproducible from the repo | Streamlit |

## 5. Known limitations

| Limitation | Effect | Planned improvement |
|---|---|---|
| Runs depend on the laptop being awake | A missed day waits for the next run | Same Compose file on a small EC2 instance |
| Local Postgres only | One machine; Snowflake not in use | Switch the dbt target to Snowflake; measure the SQL changes |
| Backfill completeness not checked automatically | Relies on one manual count from November | Automated reconciliation: source count vs manifests vs Bronze, per month |
| Corrections later than two days may not be fetched | If the source does not move a correction's load timestamp, it is not fetched | Periodic longer re-extract compared with Bronze |
| Deletions at the source are not detected | Deleted records stay in the platform | Same periodic re-extract |
| The two-day overlap is not measured | Whether it is too small or too large is unknown | Log how many rows inside the overlap were new |
| Bronze in Postgres keeps only the newest version of each file | Older file versions only in S3 | Accepted; any incremental model must treat a file reload as a possible deletion |
| One weather point for the whole city | Weather effects are citywide | — |
| Schema check covers columns, not types | A type change is caught later, in dbt | Type checks at ingest |
| A new source needs its own ingest code | Adding sources takes development work | A generic source template |
| No pipeline health page in the dashboard | Status is read from the ops views | Health page in Metabase |
| No continuous integration | Tests run by hand | CI on every change |
| Daily batch only | No real-time view | Streaming extension (designed) |

## 6. Future work

1. **Incremental Silver models**, where a measured time saving justifies them; keep a scheduled full rebuild as a safety net.
2. **Cloud:** Snowflake as the warehouse, Airflow on EC2, CI on every change, alerts on failed or stale runs.
3. **Data completeness:** automated backfill reconciliation and a periodic longer re-extract for late corrections and deletions.
4. **Streaming** for police calls, as designed: change events into a separate live layer, with the daily batch as the source of truth.
5. **Official weather warnings** (heat, flood, high wind) as a new weather dimension; they carry the only measured police weather effects.
