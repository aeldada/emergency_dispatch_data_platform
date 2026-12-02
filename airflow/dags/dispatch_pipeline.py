"""Daily dispatch pipeline.

Fetches new fire/EMS and police calls from the DataSF API and the weather history and
forecast from Open-Meteo into the S3 Bronze bucket (all four sources in parallel) and
loads the new S3 files into the local Postgres warehouse. Then it runs the Bronze checks
(tests that read only the raw Bronze tables), and finally one full dbt build: seeds,
Silver, quarantine, Gold and marts with all their tests, in dependency order.

Weather is an added layer (D-01): a weather failure must not block the core pipeline.
  weather_gate          waits for both weather ingest tasks, whatever their result
                        (trigger rule all_done), so load_to_postgres still runs and loads
                        the SODA data (and any weather file that was saved) when weather
                        fails. A SODA failure still stops the load, as before (all_success).
  check_weather_ingest  runs only when a weather ingest task failed (trigger rule
                        one_failed) and then fails with a clear message. It is a leaf task,
                        so the run ends "failed" and the weather failure stays visible;
                        dbt_build is the other leaf, so a core failure still fails the run.
                        Otherwise it is skipped. (Owner decision E1, 2026-12-02; may be
                        replaced when pipeline health is decided.)
A missed weather day is self-healing: the history watermark does not move, so the next
successful run re-reads from (watermark − overlap_days).

Every task calls the project's own commands from the project virtualenv in the image.
Runs daily at 14:30 UTC; no catch-up of missed days; one run at a time.
Created paused: the first run is triggered by hand.
"""

from datetime import datetime, timedelta

from airflow.exceptions import AirflowFailException
from airflow.providers.standard.operators.bash import BashOperator
from airflow.providers.standard.operators.empty import EmptyOperator
from airflow.providers.standard.operators.python import PythonOperator
from airflow.sdk import DAG
from airflow.utils.trigger_rule import TriggerRule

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

WEATHER_INGEST_TASKS = ["ingest_weather_history", "ingest_weather_forecast"]


def fail_on_weather_ingest_failure():
    """Runs only when a weather ingest task failed (trigger rule one_failed): fail the run.

    AirflowFailException: no retry, the failure is already final.
    """
    raise AirflowFailException(
        "Weather ingest failed: see the red task among "
        + ", ".join(WEATHER_INGEST_TASKS)
        + ". The core pipeline (SODA load and dbt build) ran without new weather data; "
        "the next successful run re-reads the missed hours from the watermark."
    )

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
    weather_gate = EmptyOperator(
        task_id="weather_gate",
        trigger_rule=TriggerRule.ALL_DONE,     # weather result never blocks the load
    )
    check_weather_ingest = PythonOperator(
        task_id="check_weather_ingest",
        python_callable=fail_on_weather_ingest_failure,
        trigger_rule=TriggerRule.ONE_FAILED,   # runs only when a weather ingest failed
    )
    load_to_postgres = step("load_to_postgres", f"{PY} -m src.localwarehouse.load_s3_to_postgres")
    dbt_bronze_checks = step(
        "dbt_bronze_checks", f"{DBT} test {DBT_DIRS} --select {BRONZE_CHECKS_ARG}"
    )
    dbt_build = step("dbt_build", f"{DBT} build {DBT_DIRS} --exclude {BRONZE_CHECKS_ARG}")

    weather_ingest = [ingest_weather_history, ingest_weather_forecast]
    weather_ingest >> weather_gate
    weather_ingest >> check_weather_ingest
    (
        [ingest_fire_ems, ingest_police, weather_gate]
        >> load_to_postgres
        >> dbt_bronze_checks
        >> dbt_build
    )
