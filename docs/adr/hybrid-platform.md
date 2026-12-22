# Architecture decision: hybrid platform — local orchestration and warehouse, S3 raw storage, cloud-ready

- **Status:** Accepted; implemented as the local build. The Snowflake warehouse and the cloud scale-up are designed, not built.
- **First written:** 18 November 2026 · **Last reviewed against the code:** 14 December 2026

## Context

The capstone guide allows a local, cloud or hybrid setup and asks for the choice and the pipeline pattern (Lambda, Kappa or a variation) in a decision record.

| Fact | Basis |
|---|---|
| A fully local setup is feasible: full load about 2.6 minutes, heaviest transform about 8 seconds, disk use about 7 % of free space | Measured in the volume test |
| The slow part is the API download (about 4 hours for both full histories), not compute | Measured |
| Daily volume is small: about 2,900 rows | Measured |
| The portal publishes once a day, around 12:05 (fire/EMS) and 13:14 (police) UTC in winter | Measured |
| Streaming is an optional extra, shown by explaining scalability or by a prototype | Coach |
| The police live feed is a polled snapshot; load timestamps change on every poll and about 20 % of calls leave the feed while still open | Measured |
| AWS and Snowflake are the most requested platform skills in job postings and were used in the bootcamp | Documented |
| The laptop must be awake at schedule time; one long download was lost to laptop sleep | Measured |

## Decision

1. **Hybrid setup, as built:**
   - **AWS S3** (own account, `eu-central-1`, versioning on): raw JSON as received, manifests, and the watermark and backfill progress files. S3 is the source of truth for raw data.
   - **Local, one Docker Compose file:** Airflow (orchestration), Python ingestion and loader, PostgreSQL 17.2 as the warehouse, dbt for every modelled layer, Metabase for the dashboard.
   - **Warehouse data** lives in a named Docker volume. It is a rebuildable copy: S3 plus dbt can recreate it.
2. **Build sequence: local first, Snowflake next.** On the coach's suggestion, the core pipeline was built and run locally first: S3 → local Postgres `bronze` → dbt (Silver, Gold, marts). The same dbt project can move to Snowflake by switching the target; Snowflake is not used by the pipeline today.
3. **Pipeline pattern: Lambda-style, batch first.**
   - **Batch layer (built):** the daily batch is the source of truth for all outputs.
   - **Speed layer (designed, not built):** a poller reads police live snapshots every few minutes and sends only real changes (hash of business fields, load metadata excluded; event ID from previous and new state) through Amazon Data Firehose into a separate `live` schema, with every record archived to S3 `events/`. The daily batch overwrites the live rows with the final state.
   - Not Kappa: the sources load once a day and the product is a 7-day outlook.
4. **Streaming-ready choices already in place:** one S3 bucket separated by prefix; each source on its own path and watermark; the live layer would be a separate schema, so it can be added without touching the batch paths.
5. **Watermarks in S3, one versioned file per source.** The watermark tracks extraction, and extraction ends in S3. Ingestion keeps working when the warehouse is down, needs only S3 access, and keeps every earlier watermark through versioning. The run log in `ops.run_log` records the watermark before and after each run.
6. **Orchestration:** one Airflow DAG, daily at 14:30 UTC (after both portal loads), one run at a time, no catch-up runs: a missed day is re-read from the watermark on the next run. Weather is an add-on behind a gate, so a weather failure never blocks the core.
7. **Dashboard: Metabase**, reading only the marts and ops schemas through a read-only login. Dashboards are rebuilt from files in the repository by a setup script, so they are versioned and reproducible.
8. **Security:** least privilege per component. The ingestion IAM user may read and write objects only under its own prefixes (raw data, manifests, state) and cannot delete anything. The dashboard login reads only the marts and ops schemas. Secrets are kept in one `.env` file (git-ignored, with a committed `.env.example`), passed to the containers by Compose, and never appear in logs, manifests or code.
9. **Scale-up path (designed, not built): the same Docker Compose on a small EC2 instance.** It removes the dependency on the laptop being awake, and an IAM instance role replaces the long-lived access key. Estimated effort about 1–1.5 days (not measured).

```
 Built today                                               Designed, not built
 ───────────                                               ───────────────────
 APIs ─► Python ingestion ─► S3 raw/ + state/              Police live feed ─► poller ─► Firehose
                  │                                                              │
          Airflow │ (laptop, Docker Compose)                      S3 events/ ◄───┴───► live schema
                  ▼                                                                    ▲
         Postgres bronze ─► dbt ─► Silver ─► Gold ─► marts ─► Metabase                 │
                                                  └──── daily batch replaces live rows ┘
 Next: same dbt project on Snowflake · same Compose file on EC2
```

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| Fully local, without S3 | Fewest job-relevant skills; no permanent raw archive outside the laptop |
| Fully cloud from the start (managed Airflow, cloud compute) | Most setup in a short project; compute is not the bottleneck |
| Snowflake first | Paused, not dropped; local first was faster to build and keeps the project runnable after the trial |
| Silver and Gold as files in S3 (lakehouse with DuckDB, Athena or Glue) | A bigger change: new engine and new permissions |
| Kappa (everything as a stream) | The sources load once a day |
| Speed layer through Kafka | Valid, but needs a running cluster; Firehose is managed |
| Scale-up through managed Airflow (MWAA) | Billed per hour even when idle, far above the budget |
| Scheduling with GitHub Actions | Not an orchestrator: no task dependencies, per-step retries or monitoring |
| Airflow catch-up runs | Replaced by the watermark: the next run re-reads missed days anyway |
| Streamlit dashboard | Originally planned; Metabase was chosen on the coach's suggestion, because standard charts need no custom code and its setup script keeps the dashboards reproducible |

## Consequences

**Positive**
- Raw data and ingestion state survive any change of warehouse.
- Reprocessing reads S3 instead of repeating the 4-hour API download.
- The whole platform is code in the repository: pipeline, models, dashboards.
- Streaming and cloud scale-up are possible without redesign.

**Negative and risks**

| Risk | Mitigation |
|---|---|
| Laptop asleep or off at 14:30 UTC | Missed days are re-read from the watermark; freshness limits flag stale data; EC2 path designed |
| Long-lived ingestion access key on the laptop | Git-ignored `.env` with restricted file permissions; removed on the EC2 path |
| SQL written for Postgres may need changes on Snowflake (JSON parsing, time-zone functions, percentiles) | Size not measured; to check when the target is switched |
| The Snowflake trial ends in late December | The local build does not depend on it |

## Review notes (14 December 2026)

Changes from the first version, all reflected above:

- The warehouse is local Postgres, not Snowflake; Bronze is loaded by a Python loader, not by a Snowflake COPY task.
- The run log lives in the Postgres `ops` schema, not in Snowflake.
- The dashboard is Metabase, not Streamlit.
- The schedule is 14:30 UTC, and catch-up runs are off.
- The initial backfill is loaded by the pipeline from the API (resumable, month by month), not from a one-off file upload.
- S3 versioning is enabled (checked 14 December 2026); whether a lifecycle rule removes old versions is not verified.
