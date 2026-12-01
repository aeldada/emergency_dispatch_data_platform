"""Daily dispatch pipeline.

Fetches new fire/EMS and police calls from the DataSF API and the weather history and
forecast from Open-Meteo into the S3 Bronze bucket (all four sources in parallel) and loads the new S3 files into the local Postgres warehouse.
Then it runs the Bronze checks (tests that read only the raw Bronze tables), and finally
one full dbt build: seeds, Silver, quarantine, Gold and marts with all their tests,
in dependency order.

Every task calls the project's own commands from the project virtualenv in the image.
Runs daily at 14:30 UTC; no catch-up of missed days; one run at a time.
Created paused: the first run is triggered by hand.
"""

from datetime import datetime, timedelta

from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import DAG

PROJECT_DIR = "/opt/dispatch"
PY = "/opt/project-venv/bin/python"
DBT = "/opt/project-venv/bin/dbt"
# dbt reads these as options of the subcommand: always place them after it
DBT_DIRS = f"--project-dir {PROJECT_DIR}/dbt --profiles-dir {PROJECT_DIR}/dbt"

# Tests that read only the Bronze tables: run right after the load, and left out of the build.
BRONZE_CHECKS = [
    "bronze_positions_are_unique",
    "fire_ems_unit_no_bronze_row_without_received_time",
    "police_call_no_bronze_row_without_received_time",
]
BRONZE_CHECKS_ARG = " ".join(BRONZE_CHECKS)

with DAG(
    dag_id="dispatch_pipeline",
    schedule="30 14 * * *",
    start_date=datetime(2026, 11, 1),
    catchup=False,
    max_active_runs=1,
    is_paused_upon_creation=True,
    default_args={"retries": 1, "retry_delay": timedelta(minutes=2)},
    tags=["dispatch"],
) as dag:

    def step(task_id, command):
        return BashOperator(task_id=task_id, bash_command=command, cwd=PROJECT_DIR)

    ingest_fire_ems = step("ingest_fire_ems", f"{PY} -m src.bronze.ingest --source fire_ems")
    ingest_police = step("ingest_police", f"{PY} -m src.bronze.ingest --source police")
    ingest_weather_history = step(
        "ingest_weather_history", f"{PY} -m src.bronze.weather_ingest --source weather_history"
    )
    ingest_weather_forecast = step(
        "ingest_weather_forecast", f"{PY} -m src.bronze.weather_ingest --source weather_forecast"
    )
    load_to_postgres = step("load_to_postgres", f"{PY} -m src.localwarehouse.load_s3_to_postgres")
    dbt_bronze_checks = step(
        "dbt_bronze_checks", f"{DBT} test {DBT_DIRS} --select {BRONZE_CHECKS_ARG}"
    )
    dbt_build = step("dbt_build", f"{DBT} build {DBT_DIRS} --exclude {BRONZE_CHECKS_ARG}")

    (
        [ingest_fire_ems, ingest_police, ingest_weather_history, ingest_weather_forecast]
        >> load_to_postgres
        >> dbt_bronze_checks
        >> dbt_build
    )
