# Emergency Dispatch Data Platform

A daily, rerun-safe data pipeline for San Francisco fire/EMS and police dispatch data, with weather as an added layer. It answers three questions for emergency operations planners: how many calls are coming in the next 7 days, how fast help arrives, and whether the numbers can be trusted.

```
SODA API + Open-Meteo → S3 Bronze (raw, versioned) → Postgres bronze → dbt Silver → Gold → marts → Metabase
                         orchestrated daily at 14:30 UTC by Airflow; everything runs from one Docker Compose file
```

## Documentation

| Document | Content |
|---|---|
| `docs/architecture.md` | Components, decisions, storage layout, layers, access, scalability |
| `docs/data-model.md` | Every layer and table, with its grain, keys and rules |
| `docs/testing-and-validation.md` | Test layers, data quality checks, validation evidence, known gaps |
| `docs/logging-and-error-handling.md` | DAG dependencies, retries, failure behaviour, run log, status rules |
| `docs/runbook.md` | Daily check, common failures and what to do |
| `docs/decisions-and-limitations.md` | Key technical decisions, known limitations, future work |
| `docs/adr/` | Architecture decision records: incremental loading, hybrid platform |
| `docs/data-catalog/` | Source catalogs: fire/EMS and police dispatch datasets, Open-Meteo history and forecast (snapshot 2026-11-13) |
| `AWS_SETUP_MANUAL.md` | Manual AWS console steps that go with `aws_setup.sh` |

## Prerequisites

- Docker with Docker Compose
- Python 3.12 with a virtual environment, for host tools and tests
- An AWS account with the project bucket and an ingestion IAM user, created by `aws_setup.sh` (manual steps in `AWS_SETUP_MANUAL.md`)
- A SODA app token from data.sf.gov

## Setup

```bash
# 1. Secrets: copy the template and fill in every value (never commit .env)
cp .env.example .env

# 2. Python environment for host tools and tests
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt -r requirements-dev.txt -r requirements-dbt.txt

# 3. Data volumes: created once, reused by name, never removed by Compose
docker volume create emergency_dispatch_data_platform_pg_data
docker volume create dispatch_airflow_airflow-db-volume
docker volume create dispatch_metabase_app_db

# 4. Start the stack
docker compose up -d --build
docker compose ps -a        # all services healthy; airflow-init exited (0)
```

Never run `docker compose down -v` or prune volumes: the warehouse, Airflow and Metabase data live in these external volumes.

## Running the pipeline

- **Airflow UI:** http://localhost:8081 (admin login from `.env`). The DAG `dispatch_pipeline` is created paused: unpause it, or trigger the first run by hand.
- **First run:** a source without a watermark in S3 starts with the full historical backfill, month by month (this takes hours and resumes after an interruption). Later runs are incremental.
- **Schedule:** daily at 14:30 UTC, one run at a time, no catch-up of missed days (the next run re-reads them from the watermark).
- **dbt by hand:** `bin/dbt.sh build` builds into the `dev_*` schemas; add `--target prod` only on purpose. The DAG always uses `--target prod`.
- **Status:** `select * from ops.pipeline_status;` in the warehouse (host port 5433).

### dbt targets: dev and prod

Both targets use the same warehouse database.

- `dev` (the default, and what `bin/dbt.sh` uses unless you pass `--target`): models and
  seeds go to `dev_silver`, `dev_gold`, `dev_marts`, `dev_quarantine` and `dev_ops`.
  Sources are only read: `bronze` and the Python-owned tables in `ops`.
- `prod`: `silver`, `gold`, `marts`, `quarantine`, `ops` - the schemas the dashboard reads.
  The DAG passes `--target prod` to every dbt call; by hand only on purpose.

`bin/dbt.sh` writes dbt's artifacts to `dbt/target-host/`, so a run from the host never
overwrites the `dbt/target/run_results.json` that the Airflow tasks collect.

## Dashboard (Metabase)

One dashboard, **Emergency dispatch**, at http://127.0.0.1:3001, built from the dbt marts and the `ops` run tables, on two tabs:

- **Emergency dispatch** (with a department filter), top to bottom: key numbers, expected calls (the department outlook from today), weather effects on calls, response time and busiest times.
- **Pipeline health** (no filter): overall status, recent runs with retries, source freshness, rows per layer, quarantined rows per rule, dbt results and forecast accuracy.

Every question is plain SQL over `marts` and `ops` tables; business logic stays in dbt, and no page shows single incidents. Metabase reads the warehouse with the read-only login `dashboard_reader` (marts and ops only).

```bash
# 1. Read-only role in the warehouse (password from .env, sent on stdin)
{ printf "\\set reader_password '%s'\n" "$(grep '^DASHBOARD_READER_PASSWORD=' .env | cut -d= -f2-)"
  cat dashboard/warehouse_role/dashboard_reader.sql
} | docker compose exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'

# 2. Start Metabase, then create admin, connection, questions and the dashboard (safe to rerun)
docker compose up -d metabase-db metabase
python -m dashboard.setup_metabase

# 3. Check every question as dashboard_reader
python -m dashboard.check_questions
python -m dashboard.verify_metabase cards
```

The Metabase keys are listed in `.env.example`: `METABASE_DB_PASSWORD`, `MB_ENCRYPTION_SECRET_KEY` (at least 16 characters, for example from `openssl rand -base64 32`; keep it, Metabase needs it to read its saved connection), `DASHBOARD_READER_PASSWORD`, `METABASE_ADMIN_EMAIL`, `METABASE_ADMIN_PASSWORD`.

To change a page, edit its SQL file or `dashboard/dashboards.yml` and run `python -m dashboard.setup_metabase` again; changes made by hand in the Metabase UI are replaced on the next run. A question or dashboard removed from `dashboards.yml` is archived (Metabase trash, can be restored), never deleted.

Weather data by [Open-Meteo.com](https://open-meteo.com/), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

## Testing

```bash
pytest                              # unit tests, no network
bin/dbt.sh build                    # models and all dbt tests, dev schemas
docker compose exec airflow-scheduler python /opt/dispatch/tests/test_dispatch_pipeline_dag.py   # DAG tests
```

Integration checks against real S3 and Postgres are in `tests/integration/` (see the README there). Details: `docs/testing-and-validation.md`.

## Repository layout

```
├── src/
│   ├── bronze/            ingestion: APIs → S3 (raw JSON pages, manifests, schema check)
│   ├── localwarehouse/    S3 → Postgres bronze (load log with S3 ETags)
│   ├── ops/               run log, Airflow callbacks, dbt result collector, JSON logs
│   ├── config.py          loads config/config.yaml and secrets from .env
│   ├── soda_client.py     SODA API client (paging, retries)
│   └── watermark.py       watermark stores (local and S3)
├── dbt/                   models (silver, quarantine, gold, marts, ops), seeds, tests, analyses
├── airflow/               Airflow image and the DAG
├── dashboard/             Metabase questions (SQL), page layout, setup and check scripts
├── tests/                 unit tests; integration checks in tests/integration/
├── docs/                  documentation (see the table above)
├── config/config.yaml     public settings: datasets, overlap, expected columns, bucket
├── bin/dbt.sh             runs dbt from the host
├── aws_setup.sh           creates and checks the AWS resources
├── docker-compose.yml     the whole stack
└── .env.example           secret names, no values
```
