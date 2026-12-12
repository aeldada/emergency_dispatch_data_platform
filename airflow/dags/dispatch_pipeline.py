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

Pipeline health (Stage 11, owner decisions H1-H7, X1-X4, 2026-12-02):
  * Run log dispatch_pg.ops.run_log, one row per run_id x step x source x attempt
    (src/ops/run_log.py). Every task has the four run-log callbacks
    (src/ops/airflow_callbacks.py): they own the attempt row and its status.
  * Every BashOperator gets PIPELINE_RUN_ID ({{ run_id }}), PIPELINE_ATTEMPT
    ({{ ti.try_number }}) and PIPELINE_STEP (task_id); the Python steps add their
    metrics to the same row and write JSON log lines.
  * The dbt tasks collect their results right after each dbt call, inside the same
    command (src/ops/dbt_results.py); the task returns dbt's exit code.
  * dbt_bronze_checks first runs dbt source freshness (warn only; its exit code is
    ignored), then the Bronze tests.
  The task graph, trigger rules and leaves are unchanged.

Run counts: dbt_build ends with a second dbt call that builds ops.pipeline_run_row_count
and its tests, after the main build's results are collected; it never changes the task's
exit code (the main build's).

Dev environment: every dbt call passes --target prod. Without it dbt would use the
profile's default target dev, which writes to the dev_ schemas.
"""

import sys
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
# dbt reads these as options of the subcommand: always place them after it.
# --target prod on every dbt call: the profile's default target is dev (dev_ schemas).
DBT_DIRS = f"--project-dir {PROJECT_DIR}/dbt --profiles-dir {PROJECT_DIR}/dbt --target prod"
DBT_TARGET = f"{PROJECT_DIR}/dbt/target"

# The run-log callbacks run in Airflow's own Python: make the repo's src/ importable.
if PROJECT_DIR not in sys.path:
    sys.path.insert(0, PROJECT_DIR)
from src.ops.airflow_callbacks import run_log_callbacks  # noqa: E402
from src.ops.run_log import ALL  # noqa: E402

# Tests that read only the Bronze tables: run right after the load, and left out of the build.
BRONZE_CHECKS = [
    "bronze_positions_are_unique",
    "fire_ems_unit_no_bronze_row_without_received_time",
    "police_call_no_bronze_row_without_received_time",
]
BRONZE_CHECKS_ARG = " ".join(BRONZE_CHECKS)

# Run counts (ops.pipeline_run_row_count): built in its own dbt call after the main build
# and its result collector, so it can read this run's node results; excluded from the main build.
RUN_COUNTS_MODEL = "pipeline_run_row_count"

WEATHER_INGEST_TASKS = ["ingest_weather_history", "ingest_weather_forecast"]

# Longest time one attempt of a task may run before Airflow stops it and marks it failed.
STEP_TIMEOUTS = {
    "ingest_police": timedelta(minutes=20),
    "ingest_fire_ems": timedelta(minutes=20),
    "ingest_weather_history": timedelta(minutes=5),
    "ingest_weather_forecast": timedelta(minutes=5),
    "load_to_postgres": timedelta(minutes=15),
    "dbt_bronze_checks": timedelta(minutes=10),
    "dbt_build": timedelta(minutes=60),
}
# Tasks not listed above (weather_gate, check_weather_ingest).
DEFAULT_TASK_TIMEOUT = timedelta(minutes=5)
# Longest time a whole DAG run may last before Airflow marks it failed.
DAGRUN_TIMEOUT = timedelta(hours=3)


def collect_dbt_results(kind):
    """Shell snippet: collect the results of the dbt call that started at $t0.
    The collector always exits 0, so it never changes the task result (X1)."""
    return (f"{PY} -m src.ops.dbt_results --kind {kind} --target-path {DBT_TARGET} "
            f"--started-at $t0")


# Freshness first (warn only, exit code ignored), then the Bronze tests; the task returns
# the exit code of dbt test.
DBT_BRONZE_CHECKS_COMMAND = (
    f"t0=$(date +%s); {DBT} source freshness {DBT_DIRS} --select source:bronze; "
    f"{collect_dbt_results('freshness')}; "
    f"t0=$(date +%s); {DBT} test {DBT_DIRS} --select {BRONZE_CHECKS_ARG}; rc=$?; "
    f"{collect_dbt_results('test')}; exit $rc"
)
# Main build, its collector, then the run counts call and its collector. The counts call
# always runs (also after a failed build); the task returns the main build's exit code,
# so a counts failure never fails the task.
DBT_BUILD_COMMAND = (
    f"t0=$(date +%s); {DBT} build {DBT_DIRS} --exclude {BRONZE_CHECKS_ARG} {RUN_COUNTS_MODEL}; "
    f"rc=$?; {collect_dbt_results('build')}; "
    f"t0=$(date +%s); {DBT} build {DBT_DIRS} --select {RUN_COUNTS_MODEL}; "
    f"{collect_dbt_results('counts')}; exit $rc"
)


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
    dagrun_timeout=DAGRUN_TIMEOUT,
    default_args={
        "retries": 1,
        "retry_delay": timedelta(minutes=2),
        "execution_timeout": DEFAULT_TASK_TIMEOUT,
    },
    tags=["dispatch"],
) as dag:

    def step(task_id, command, source=ALL):
        """BashOperator with the shared run id, attempt and step, and the run-log callbacks.

        append_env=True: the variables are added to the container environment (PG_*,
        AWS_*, ...), not used instead of it.
        """
        return BashOperator(
            task_id=task_id,
            bash_command=command,
            cwd=PROJECT_DIR,
            env={
                "PIPELINE_RUN_ID": "{{ run_id }}",
                "PIPELINE_ATTEMPT": "{{ ti.try_number }}",
                "PIPELINE_STEP": task_id,
            },
            append_env=True,
            execution_timeout=STEP_TIMEOUTS[task_id],
            **run_log_callbacks(source),
        )

    ingest_fire_ems = step(
        "ingest_fire_ems", f"{PY} -m src.bronze.ingest --source fire_ems", "fire_ems"
    )
    ingest_police = step("ingest_police", f"{PY} -m src.bronze.ingest --source police", "police")
    ingest_weather_history = step(
        "ingest_weather_history", f"{PY} -m src.bronze.weather_ingest --source weather_history",
        "weather_history",
    )
    ingest_weather_forecast = step(
        "ingest_weather_forecast", f"{PY} -m src.bronze.weather_ingest --source weather_forecast",
        "weather_forecast",
    )
    weather_gate = EmptyOperator(
        task_id="weather_gate",
        trigger_rule=TriggerRule.ALL_DONE,     # weather result never blocks the load
        **run_log_callbacks(),                 # with callbacks the gate really runs (one row)
    )
    check_weather_ingest = PythonOperator(
        task_id="check_weather_ingest",
        python_callable=fail_on_weather_ingest_failure,
        trigger_rule=TriggerRule.ONE_FAILED,   # runs only when a weather ingest failed
        **run_log_callbacks(),
    )
    load_to_postgres = step("load_to_postgres", f"{PY} -m src.localwarehouse.load_s3_to_postgres")
    dbt_bronze_checks = step("dbt_bronze_checks", DBT_BRONZE_CHECKS_COMMAND)
    dbt_build = step("dbt_build", DBT_BUILD_COMMAND)

    weather_ingest = [ingest_weather_history, ingest_weather_forecast]
    weather_ingest >> weather_gate
    weather_ingest >> check_weather_ingest
    (
        [ingest_fire_ems, ingest_police, weather_gate]
        >> load_to_postgres
        >> dbt_bronze_checks
        >> dbt_build
    )
