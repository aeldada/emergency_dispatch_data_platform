"""Tests T10b-01 … T10b-04 for airflow/dags/dispatch_pipeline.py (Stage 10b, weather gate).

Two ways to run (owner decision E2, 2026-12-02):
  * host pytest: skipped, Airflow is not installed in the project virtualenv;
  * in the Airflow container, as a plain script (Airflow's Python has no pytest):
      docker exec dispatch_airflow-airflow-scheduler-1 \\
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


if __name__ == "__main__":
    tests = [obj for name, obj in sorted(globals().items())
             if name.startswith("test_t10b_") and callable(obj)]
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
