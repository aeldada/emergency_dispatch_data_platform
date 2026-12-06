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
├── docker-compose.yml          # whole stack: warehouse `dispatch_pg` (host port 5433) + Airflow (UI port 8081)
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
