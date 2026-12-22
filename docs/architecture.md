# Architecture

Emergency Dispatch Data Platform · checked against the code (14 December 2026)

## 1. What the platform does

San Francisco emergency operations managers and shift planners need three answers every day:

- How many calls are coming in the next 7 days?
- How fast does help arrive?
- Can these numbers be trusted?

The platform collects public dispatch data for fire/EMS and police, plus weather, once a day. It turns them into tested, modelled tables, shows the results on dashboards, and records the health of every pipeline run in its own monitoring tables.

## 2. The platform on one page

```
 Sources                AWS S3 (versioned)              Local, one Docker Compose file
 ───────                ──────────────────              ──────────────────────────────────────────
 SODA API      ─┐       raw/<source>/load_date=…/  ─►   Airflow (daily 14:30 UTC)
 fire/EMS,      ├─────► run_…/  raw JSON + manifests    ingest → load → Bronze checks → dbt build
 police         │       state/  one watermark per          │
 Open-Meteo    ─┘               source                     ▼
 weather                                               Loader: S3 files → Postgres bronze
                                                           │
                                                           ▼
                                                       Postgres + dbt
                                                       bronze → Silver → Gold → marts
                                                       quarantine (rejected rows)
                                                       ops (run history, never rebuilt)
                                                           │
                                                           ▼
                                                       Metabase (read-only login)
```

Data moves left to right. Raw data lands unchanged in S3, which is the permanent record. A loader copies new files into a local Postgres database, where dbt builds every other layer. Metabase shows the marts through a read-only login; pipeline health is read from the ops views.

## 3. Components

| Component | Technology | Role |
|---|---|---|
| Ingestion | Python (`src/bronze/`), `requests`, `boto3` | Pulls new and changed records from the APIs and writes them to S3 as JSON pages with a manifest |
| Raw storage | AWS S3, bucket in `eu-central-1`, versioning on | Permanent, append-only record of everything received; also holds the watermarks |
| Loader | Python (`src/localwarehouse/load_s3_to_postgres.py`), `psycopg` | Copies new or changed S3 files into the `bronze` schema of Postgres |
| Warehouse | PostgreSQL 17.2 in Docker (`dispatch_pg`) | Compute and storage for all modelled layers |
| Transformation | dbt Core 1.12.7 with dbt-postgres 1.11.0 | Silver, Gold, marts, quarantine and ops models, with tests and contracts |
| Orchestration | Apache Airflow 3.0.4 (custom image) | One DAG, `dispatch_pipeline`, daily at 14:30 UTC |
| Serving | Metabase (open-source edition) | One dashboard with two tabs: Emergency dispatch (key numbers, expected calls, weather effects, response time, busiest times) and Pipeline health |
| Packaging | Docker Compose, pinned image and library versions | One file starts the whole stack |

## 4. Key architecture decisions

Each decision is recorded with its alternatives in `docs/adr/` and `docs/decisions-and-limitations.md`. The short version:

| Decision | Why | Alternative not chosen |
|---|---|---|
| **ELT, not ETL**: raw data lands unchanged; all transformations run in dbt | Raw data can be reprocessed when a rule changes; transformations are versioned, tested SQL | Cleaning data during ingestion (a wrong rule would destroy the original) |
| **Daily batch** | The source portal publishes once a day; planners look 7 days ahead | Streaming (designed as a future extension, see section 8) |
| **S3 as the raw layer**, Postgres as the compute layer | Storage and compute are separate: the warehouse can change without re-ingesting | Storing raw data only in the warehouse (lost if the warehouse changes) |
| **Local Postgres first, Snowflake next** | Built locally first on the coach's suggestion; the same dbt project moves to Snowflake by switching the target | Snowflake first (setup paused, not dropped) |
| **Medallion layers**: Bronze → Silver → Gold → marts | Each layer has one job; problems are fixed in one place | One transformation from raw to report |
| **Star schema in Gold** | Shared dimensions (time, area, service) give fire and police one definition of each | One big table |
| **Incremental ingestion, full rebuild in dbt** | Ingestion is incremental already; a full rebuild of about 16 million rows takes about half an hour and is always correct, even when the source corrects old records | Incremental Silver models (future work) |
| **Weather as an add-on** | Dispatch data is the core; weather explains changes in demand. A weather failure must not stop the core | Weather as part of the core path |

## 5. Storage layout and history

**S3 bucket, one bucket separated by prefix:**

| Prefix | Content |
|---|---|
| `raw/<source>/load_date=<date>/run_<id>/page_NNNN.json` | Daily incremental pages |
| `raw/<source>/backfill/month=YYYY-MM/` and `…/backfill/undated/` | Historical backfill, one folder per month, plus records without a call date |
| `manifests/<source>/…` | One manifest per run or backfill month: file, rows, bytes, SHA-256 checksum |
| `state/` | One watermark file per source, and the backfill progress files |

**Where history lives.** S3 versioning is enabled, so when a file is rewritten its earlier version is kept: S3 is the full raw history. Postgres `bronze` is the current, queryable copy. The loader replaces a file's rows when that file changes in S3 (new ETag), so Postgres holds the newest version of each file, while every earlier version stays in S3. This keeps reruns free of duplicates. Not verified yet: whether a lifecycle rule deletes old S3 versions after some time.

## 6. Layers in Postgres

| Schema | Built by | Content | Rebuilt each run? |
|---|---|---|---|
| `bronze` | Loader | Raw JSON records, one row per record per file, with file name, row number and load time | Only changed files are reloaded |
| `silver` | dbt | Typed, cleaned, one row per business key (newest version wins) | Yes |
| `quarantine` | dbt | Records that break a rule, with the reason and the original JSON | Yes |
| `gold` | dbt | Star schema: facts and shared dimensions | Yes |
| `marts` | dbt | One table per business question, read by the dashboard | Yes |
| `ops` | Python and dbt | Run log, dbt results per node, run counts, forecast history, pipeline status views | **No**: history tables are incremental and survive a full refresh |

Details of every table are in `docs/data-model.md`.

## 7. Environments and access

- **dbt targets:** `dev` builds into `dev_silver`, `dev_gold`, `dev_marts`, `dev_quarantine` and `dev_ops`; `prod` builds the real schemas. The DAG always passes `--target prod`; `bin/dbt.sh` defaults to `dev`.
- **Least privilege:**
  - the ingestion IAM user may read and write objects only under its own prefixes in the bucket (raw data, manifests, state) and cannot delete anything;
  - the dashboard reads through its own login, `dashboard_reader`: SELECT on `marts` and `ops` only, no temporary tables; default privileges keep that access after every rebuild;
  - secrets live in one `.env` file (git-ignored; `.env.example` lists the names), which Compose passes to the containers; they never appear in logs, manifests or code.
- **Data minimisation:** fine-grained columns (police notes, addresses, intersections, incident report numbers) stay in Bronze; tests fail the build if they reach Silver. Outputs are aggregated by area and hour or day, never single incidents.
- **Known gap:** every database role can still connect to the production database (connect only, no table access).

## 8. How the design scales

| Property | What it allows |
|---|---|
| Storage separate from compute | Change the warehouse (for example to Snowflake) without re-ingesting |
| Separation of concerns | Ingest, load, transform, orchestrate and serve are separate steps that can change independently |
| Medallion layers and shared dimensions | A new metric is a new mart; a new source is a new fact on the existing dimensions |
| Fault isolation | Optional sources such as weather can fail without stopping the core |
| Idempotent steps, state in S3 | Rerun, backfill or recover at any time |
| Containers | The Compose file is designed to run unchanged on a cloud server instead of a laptop (not tested) |

**Limits today, and the planned next step:**

| Limit | Next step |
|---|---|
| Runs depend on the laptop being awake | The same Compose file on a small EC2 instance |
| One local Postgres | Switch dbt to Snowflake; the SQL changes needed (JSON parsing, time zones, percentiles) are not measured yet |
| A new source needs its own ingest task plus configuration | A generic source template |
| Pipeline health is read from the ops views only | A pipeline health page in Metabase |
| Daily batch only | Streaming extension below |

**Streaming extension (designed, not built).** A poller would read new and changed police calls every few minutes and send change events through a stream (for example Kinesis Firehose) into a separate `events/` prefix and a separate `live` schema. The daily batch stays the source of truth and replaces the live rows each day. Limit: the public dataset is published once a day, so a poller can only approximate real time; true streaming needs a real-time feed from the dispatch system.
