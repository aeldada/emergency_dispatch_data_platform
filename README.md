## Repository layout

```text
emergency_dispatch_data_platform/
├── src/
│   ├── bronze/                 # ingestion: SODA API → S3 Bronze (raw JSON pages + manifests)
│   ├── localwarehouse/         # S3 Bronze → local PostgreSQL `bronze` schema (load_s3_to_postgres.py)
│   ├── config.py               # shared: loads config/config.yaml + secrets from .env
│   ├── soda_client.py          # shared: SODA API client (retries, paging)
│   └── watermark.py            # shared: watermark stores (local + S3)
├── tests/                      # unit tests, no network (pytest)
│   └── integration/
│       └── bronze/             # Stage 2 checks (T2-xx) against real S3 + Postgres; see its README
├── config/                     # config.yaml: public, non-secret settings (datasets, bucket, region)
├── dbt/                        # added in Stage 3
├── bin/
│   └── dbt.sh                  # added in Stage 3
├── airflow/                    # Dockerfile of the Airflow image and dags/
├── dashboard/                  # Metabase pages: question SQL, page layout, setup script (see Dashboard)
├── docker-compose.yml          # whole stack: warehouse `dispatch_pg` (host port 5433) + Airflow (UI port 8081) + Metabase (3001)
├── requirements.txt            # runtime dependencies (pinned)
├── requirements-dev.txt        # development/test dependencies
└── .env.example                # template for .env: variable names, no secret values
```

`.env` holds the secrets (SODA token, AWS keys, Postgres and Snowflake credentials).
It is git-ignored and never committed; copy `.env.example` to `.env` and fill it in locally.

## Run the stack

One Compose file at the repo root runs the whole project: the warehouse Postgres
(`postgres`, container `dispatch_pg`) and Airflow (`airflow-db`, `airflow-init`,
`airflow-apiserver`, `airflow-scheduler`, `airflow-dag-processor`).
Run every command from the repo root; Compose reads `.env` from there.

```bash
docker compose up -d --build     # build the Airflow image and start everything
docker compose ps -a             # all services healthy; airflow-init exited (0)
docker compose down              # stop and remove the containers; the data volumes stay
```

Never add `-v` to `docker compose down`, and never prune volumes: both data volumes
(warehouse and Airflow metadata) are reused by name as external volumes.

- Airflow UI: http://localhost:8081 (admin login from `.env`).
- Airflow tasks reach the warehouse at `postgres:5432` on the Compose network
  (set in `docker-compose.yml`). Host tools (psql, DBeaver, `bin/dbt.sh`) use
  `localhost:5433` from `.env`.
- DAG tests, inside the scheduler container:
  `docker compose exec airflow-scheduler python /opt/dispatch/tests/test_dispatch_pipeline_dag.py`

### dbt targets: dev and prod

Both targets use the same warehouse database.

- `dev` (the default, and what `bin/dbt.sh` uses unless you pass `--target`): models and
  seeds go to `dev_silver`, `dev_gold`, `dev_marts`, `dev_quarantine` and `dev_ops`.
  Sources are only read: `bronze` and the Python-owned tables in `ops`.
- `prod`: `silver`, `gold`, `marts`, `quarantine`, `ops` - the schemas the dashboard reads.
  The DAG passes `--target prod` to every dbt call; by hand only on purpose.

`bin/dbt.sh` writes dbt's artifacts to `dbt/target-host/`, so a run from the host never
overwrites the `dbt/target/run_results.json` that the Airflow tasks collect.

## Dashboard

Metabase (open-source edition, `metabase/metabase:v0.65.8.2`) shows one dashboard,
**Emergency dispatch**, built from the dbt marts and the `ops` run tables, on two tabs.
**Emergency dispatch** (with a department filter), top to bottom: key numbers, expected
calls (the department outlook from today), weather effects on calls, response time and
busiest times. **Pipeline health** (no filter): overall status, recent runs with retries,
source freshness, rows per layer, quarantined rows per rule, dbt results and forecast
accuracy. Every question is plain SQL over `marts` and `ops` tables; business logic
stays in dbt, and no page shows single incidents.

- Services in `docker-compose.yml`: `metabase` (UI at http://127.0.0.1:3001, this
  machine only) and `metabase-db`, a separate Postgres for Metabase's own data
  (users, questions, dashboards), stored in the external volume
  `dispatch_metabase_app_db`.
- Metabase reads the warehouse as `dashboard_reader`: a read-only login role with
  SELECT on the `marts` and `ops` schemas only, no access to bronze, silver, gold or
  quarantine, and no temporary tables (the role file takes that right from `PUBLIC`).
  Default privileges give it SELECT on every table or view that dbt creates in those
  schemas, so its access survives every dbt rebuild.
- `dashboard/` holds everything needed to rebuild the dashboards:

```text
dashboard/
├── dashboards.yml                    # pages: filters, questions, layout, text cards
├── questions/<page>/<question>.sql   # one SQL file per question
├── warehouse_role/
│   ├── dashboard_reader.sql          # creates or updates the read-only role
│   └── check_dashboard_reader.sql    # PASS/FAIL checks of what the role can and cannot do
├── setup_metabase.py                 # creates admin, connection, questions, dashboards
├── check_questions.py                # runs every question as dashboard_reader
├── verify_metabase.py                # read-only checks through the Metabase API
└── manifest.py                       # reads dashboards.yml and the SQL files
```

### Keys in `.env`

Add these keys to `.env` and fill them in (no quotes, spaces or `#` in the values):

```text
METABASE_DB_PASSWORD=
MB_ENCRYPTION_SECRET_KEY=
DASHBOARD_READER_PASSWORD=
METABASE_ADMIN_EMAIL=
METABASE_ADMIN_PASSWORD=
```

- `METABASE_DB_PASSWORD`: password of Metabase's own database (`metabase-db`).
- `MB_ENCRYPTION_SECRET_KEY`: at least 16 characters, for example from
  `openssl rand -base64 32`; encrypts the stored warehouse password. Keep it: without
  it Metabase cannot read its saved connection.
- `DASHBOARD_READER_PASSWORD`: password of the warehouse role `dashboard_reader`.
- `METABASE_ADMIN_EMAIL`, `METABASE_ADMIN_PASSWORD`: the Metabase admin login created
  by the setup script.
- Optional: `METABASE_URL` when Metabase is not at `http://127.0.0.1:3001`.

### First setup

Run from the repo root, with the warehouse (`postgres`) running.

```bash
# 1. Once: the volume for Metabase's own data. Compose never creates or removes it.
#    Every "docker compose up" needs it, so create it before the next start.
docker volume create dispatch_metabase_app_db

# 2. Create or update the read-only role in the warehouse. The password is read from
#    .env and sent to psql on stdin, never as a command-line argument.
{ printf "\\set reader_password '%s'\n" "$(grep '^DASHBOARD_READER_PASSWORD=' .env | cut -d= -f2-)"
  cat dashboard/warehouse_role/dashboard_reader.sql
} | docker compose exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"'

# 3. Start Metabase and its database; wait until "metabase" is healthy (about 1-2 minutes).
docker compose up -d metabase-db metabase
docker compose ps metabase metabase-db

# 4. Create the admin user, the warehouse connection, the questions and the dashboard.
#    Safe to run again: it updates what exists instead of adding copies, and archives
#    dashboards and questions of the collection that dashboards.yml no longer lists.
python -m dashboard.setup_metabase

# 5. Check that every question returns rows as dashboard_reader, directly and through Metabase.
python -m dashboard.check_questions
python -m dashboard.verify_metabase cards
```

Check the role at any time (runs as `dashboard_reader` and rolls everything back):

```bash
docker compose exec -T postgres sh -c 'psql -q -U dashboard_reader -d "$POSTGRES_DB"' \
  < dashboard/warehouse_role/check_dashboard_reader.sql
```

The role file must run as the role that owns the dbt models (`PG_USER`), because the
default privileges apply to objects that this role creates.

### Changing a page

Edit the SQL file or `dashboard/dashboards.yml`, then run
`python -m dashboard.setup_metabase` again. Changes made by hand in the Metabase UI to
these dashboards are replaced on the next run. A question or dashboard removed from
`dashboards.yml` is archived (Metabase trash, can be restored), never deleted. `pytest tests/test_dashboard_questions.py`
checks that every question reads only the marts its page declares.

### Notes

- Dashboard export/import (serialization) is only in the paid Metabase editions; here
  the repo files are the source and the setup script rebuilds the dashboards.
- The weather page uses weather data by [Open-Meteo.com](https://open-meteo.com/),
  licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Never add `-v` to `docker compose down` and never prune volumes; the Metabase volume
  is external like the other two.
