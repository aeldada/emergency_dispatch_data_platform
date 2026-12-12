"""Tests T10b-01 … T10b-04 (Stage 10b, weather gate) and T11-30 … T11-33 (Stage 11,
pipeline health) for airflow/dags/dispatch_pipeline.py.

Two ways to run (owner decision E2, 2026-12-02):
  * host pytest: skipped, Airflow is not installed in the project virtualenv;
  * in the Airflow container, as a plain script (Airflow's Python has no pytest):
      docker compose exec airflow-scheduler \\
          python /opt/dispatch/tests/test_dispatch_pipeline_dag.py
    Prints one line per test and exits non-zero on any failure.
No network, no database, no DAG run: the DAG file is only imported.
"""

import importlib.util
import sys
import traceback
from pathlib import Path

if __name__ != "__main__":
    import pytest

    # "airflow.sdk", not "airflow": the repo's own airflow/ folder is importable as a
    # namespace package named airflow on the host, real Airflow 3 is not installed there.
    pytest.importorskip("airflow.sdk")

DAG_FILE = Path(__file__).resolve().parents[1] / "airflow" / "dags" / "dispatch_pipeline.py"

CORE_INGEST = {"ingest_fire_ems", "ingest_police"}
WEATHER_INGEST = {"ingest_weather_history", "ingest_weather_forecast"}

# task_id -> expected upstream task_ids (the whole DAG, as designed)
EXPECTED_UPSTREAM = {
    "ingest_fire_ems": set(),
    "ingest_police": set(),
    "ingest_weather_history": set(),
    "ingest_weather_forecast": set(),
    "weather_gate": WEATHER_INGEST,
    "check_weather_ingest": WEATHER_INGEST,
    "load_to_postgres": CORE_INGEST | {"weather_gate"},
    "dbt_bronze_checks": {"load_to_postgres"},
    "dbt_build": {"dbt_bronze_checks"},
}


def load_dag_module():
    spec = importlib.util.spec_from_file_location("dispatch_pipeline", DAG_FILE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_t10b_01_dag_imports_without_errors():
    module = load_dag_module()
    assert module.dag.dag_id == "dispatch_pipeline"


def test_t10b_02_tasks_and_dependencies_as_designed():
    dag = load_dag_module().dag
    assert set(dag.task_ids) == set(EXPECTED_UPSTREAM)
    for task_id, upstream in EXPECTED_UPSTREAM.items():
        assert set(dag.get_task(task_id).upstream_task_ids) == upstream, task_id
    # run state is decided by the leaves: dbt_build (core) and check_weather_ingest (weather)
    leaves = {t.task_id for t in dag.tasks if not t.downstream_list}
    assert leaves == {"dbt_build", "check_weather_ingest"}


def test_t10b_03_trigger_rules():
    dag = load_dag_module().dag
    assert dag.get_task("weather_gate").trigger_rule == "all_done"
    assert dag.get_task("load_to_postgres").trigger_rule == "all_success"
    assert dag.get_task("dbt_bronze_checks").trigger_rule == "all_success"
    assert dag.get_task("dbt_build").trigger_rule == "all_success"


def test_t10b_04_check_weather_ingest_fails_after_a_weather_failure():
    from airflow.exceptions import AirflowFailException

    dag = load_dag_module().dag
    check = dag.get_task("check_weather_ingest")
    assert set(check.upstream_task_ids) == WEATHER_INGEST
    assert check.trigger_rule == "one_failed"       # runs only when a weather ingest failed
    assert not check.downstream_task_ids            # a leaf: its failure fails the run
    try:
        check.python_callable()
    except AirflowFailException as error:
        assert "Weather ingest failed" in str(error)
    else:
        raise AssertionError("check_weather_ingest did not fail")


# ---- Stage 11: pipeline health (owner decisions H1-H7, X1-X4, 1-8, 2026-12-02) ----------

SOURCE_BY_TASK = {
    "ingest_fire_ems": "fire_ems",
    "ingest_police": "police",
    "ingest_weather_history": "weather_history",
    "ingest_weather_forecast": "weather_forecast",
}
CALLBACK_KINDS = ("on_execute_callback", "on_success_callback",
                  "on_retry_callback", "on_failure_callback")


def test_t11_30_every_bash_task_gets_run_id_attempt_and_step():
    from airflow.providers.standard.operators.bash import BashOperator

    dag = load_dag_module().dag
    bash_tasks = [t for t in dag.tasks if isinstance(t, BashOperator)]
    assert {t.task_id for t in bash_tasks} == CORE_INGEST | WEATHER_INGEST | {
        "load_to_postgres", "dbt_bronze_checks", "dbt_build"}
    for task in bash_tasks:
        assert task.env == {"PIPELINE_RUN_ID": "{{ run_id }}",
                            "PIPELINE_ATTEMPT": "{{ ti.try_number }}",
                            "PIPELINE_STEP": task.task_id}, task.task_id
        assert task.append_env is True, task.task_id     # keeps PG_*, AWS_* of the container


def test_t11_31_run_log_callbacks_on_every_task():
    dag = load_dag_module().dag                 # the DAG file puts /opt/dispatch on sys.path
    from src.ops.airflow_callbacks import RunLogCallback

    for task in dag.tasks:
        for kind in CALLBACK_KINDS:
            callbacks = getattr(task, kind)
            assert callbacks and len(callbacks) == 1, (task.task_id, kind)
            (callback,) = callbacks
            assert isinstance(callback, RunLogCallback), (task.task_id, kind)
            assert callback.kind == kind
            assert callback.source == SOURCE_BY_TASK.get(task.task_id, "all"), task.task_id


def test_t11_32_dbt_commands_collect_results_and_keep_dbt_exit_code():
    module = load_dag_module()
    dag = module.dag
    checks = dag.get_task("dbt_bronze_checks").bash_command
    build = dag.get_task("dbt_build").bash_command
    # freshness first, then the Bronze tests; build unchanged apart from the collector
    assert checks.index(" source freshness ") < checks.index(" test ")
    assert "--select source:bronze" in checks
    assert f"--select {module.BRONZE_CHECKS_ARG}" in checks
    assert f"--exclude {module.BRONZE_CHECKS_ARG}" in build
    assert "--kind freshness" in checks and "--kind test" in checks and "--kind build" in build
    # Run the shell logic with stubs for dbt and the collector (no dbt, no database):
    # the task exit code is dbt test's / dbt build's; freshness and collector never change it.
    stubs = (
        'dbt_stub() { case "$1" in freshness) return "$FRESH_RC";; '
        'test) return "$TEST_RC";; build) return "$BUILD_RC";; esac; }; '
        'py_stub() { echo "collector $*"; return 1; }; '
    )
    import subprocess

    def run(command, **rcs):
        command = (command.replace(module.DBT + " source freshness", "dbt_stub freshness")
                          .replace(module.DBT + " test", "dbt_stub test")
                          .replace(module.DBT + " build", "dbt_stub build")
                          .replace(module.PY, "py_stub"))
        env = {"FRESH_RC": "0", "TEST_RC": "0", "BUILD_RC": "0", "PATH": "/usr/bin:/bin"}
        env.update({k: str(v) for k, v in rcs.items()})
        return subprocess.run(["bash", "-c", stubs + command], env=env,
                              capture_output=True, text=True)

    assert run(checks).returncode == 0
    assert run(checks, FRESH_RC=1).returncode == 0      # freshness: exit code ignored
    assert run(checks, TEST_RC=1).returncode == 1       # bronze test failure fails the task
    result = run(build, BUILD_RC=2)
    assert result.returncode == 2                       # dbt's own exit code returned
    assert "collector -m src.ops.dbt_results --kind build" in result.stdout   # collector ran
    assert run(build).returncode == 0                   # collector exit 1 ignored


def test_t11_33_task_graph_unchanged_by_stage_11():
    """No new task (decisions 1 and 2): the task set, edges and leaves of T10b-02 hold."""
    dag = load_dag_module().dag
    assert len(dag.tasks) == 9
    leaves = {t.task_id for t in dag.tasks if not t.downstream_list}
    assert leaves == {"dbt_build", "check_weather_ingest"}


EXPECTED_TIMEOUT_MINUTES = {
    "ingest_police": 20,
    "ingest_fire_ems": 20,
    "ingest_weather_history": 5,
    "ingest_weather_forecast": 5,
    "load_to_postgres": 15,
    "dbt_bronze_checks": 10,
    "dbt_build": 60,
    "weather_gate": 5,
    "check_weather_ingest": 5,
}


def test_c11_every_task_has_execution_timeout_and_dag_has_dagrun_timeout():
    from datetime import timedelta

    dag = load_dag_module().dag
    assert set(dag.task_ids) == set(EXPECTED_TIMEOUT_MINUTES)
    for task_id, minutes in EXPECTED_TIMEOUT_MINUTES.items():
        assert dag.get_task(task_id).execution_timeout == timedelta(minutes=minutes), task_id
    assert dag.dagrun_timeout == timedelta(hours=3)


def test_every_dbt_call_uses_the_prod_target():
    """Every dbt call in the DAG (freshness, Bronze tests, build) passes --target prod:
    the profile's default target is dev, which writes to the dev_ schemas."""
    import re

    module = load_dag_module()
    dag = module.dag
    calls = []
    for task in dag.tasks:
        command = getattr(task, "bash_command", "") or ""
        # each dbt call runs up to the next ';' of the shell command
        calls += [m.group(0) for m in re.finditer(re.escape(module.DBT) + r"[^;]*", command)]
    assert len(calls) == 4, calls        # source freshness, test, build, run counts
    for call in calls:
        assert re.search(r"(^|\s)--target prod(\s|$)", call), call


def test_run_counts_call_follows_build_collector_and_never_changes_exit_code():
    """dbt_build: the main build excludes the run counts model; after the build's collector a
    second dbt call builds only the counts model, then its own collector (kind counts).
    The counts call runs also after a failed build, and the task always returns the main
    build's exit code, so a counts failure does not fail the task."""
    import subprocess

    module = load_dag_module()
    build = module.dag.get_task("dbt_build").bash_command
    model = module.RUN_COUNTS_MODEL
    assert model == "pipeline_run_row_count"
    main_call, counts_call = build.split(module.DBT + " build")[1:]
    assert f"--exclude {module.BRONZE_CHECKS_ARG} {model}" in main_call
    assert f"--select {model}" in counts_call and "--exclude" not in counts_call
    # order: main build, its collector, counts call, counts collector, exit
    assert (build.index("--kind build") < build.index(f"--select {model}")
            < build.index("--kind counts") < build.index("exit $rc"))

    stubs = (
        'dbt_stub() { case "$*" in *"--select ' + model + '"*) echo counts_call; return "$COUNTS_RC";; '
        '*) echo main_build; return "$BUILD_RC";; esac; }; '
        'py_stub() { echo "collector $*"; return 1; }; '
    )

    def run(build_rc, counts_rc):
        command = (build.replace(module.DBT + " build", "dbt_stub build")
                        .replace(module.PY, "py_stub"))
        env = {"BUILD_RC": str(build_rc), "COUNTS_RC": str(counts_rc), "PATH": "/usr/bin:/bin"}
        return subprocess.run(["bash", "-c", stubs + command], env=env,
                              capture_output=True, text=True)

    for build_rc, counts_rc, expected in [(0, 0, 0), (0, 1, 0), (2, 0, 2), (2, 1, 2)]:
        result = run(build_rc, counts_rc)
        assert result.returncode == expected, (build_rc, counts_rc, result.returncode)
        lines = result.stdout.split("\n")
        assert lines.index("main_build") < lines.index(next(l for l in lines if "--kind build" in l))
        assert "counts_call" in lines                                  # runs also after a failed build
        assert any("--kind counts" in l for l in lines)


if __name__ == "__main__":
    tests = [obj for name, obj in sorted(globals().items())
             if name.startswith("test_") and callable(obj)]
    failed = 0
    for test in tests:
        try:
            test()
            print(f"PASS {test.__name__}")
        except Exception:
            failed += 1
            print(f"FAIL {test.__name__}")
            traceback.print_exc()
    print(f"{len(tests) - failed} passed, {failed} failed")
    sys.exit(1 if failed else 0)
