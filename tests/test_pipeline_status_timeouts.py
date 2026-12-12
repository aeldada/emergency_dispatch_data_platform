"""The step timeouts that ops.pipeline_run_status judges with (dbt vars) equal the DAG's.

The DAG file is read with ast, not imported, so the test runs on the host without Airflow.
dbt_project.yml is read with yaml. A step whose timeout changes in the DAG but not in the
vars would otherwise be judged with the wrong limit.
"""

import ast
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parents[1]
DAG_FILE = REPO_ROOT / "airflow" / "dags" / "dispatch_pipeline.py"
DBT_PROJECT = REPO_ROOT / "dbt" / "dbt_project.yml"


def timedelta_minutes(node):
    """Minutes of a timedelta(minutes=..)/timedelta(hours=..) call node."""
    assert isinstance(node, ast.Call) and getattr(node.func, "id", None) == "timedelta", ast.dump(node)
    total = 0
    for kw in node.keywords:
        factor = {"minutes": 1, "hours": 60}[kw.arg]
        total += ast.literal_eval(kw.value) * factor
    return total


def dag_assignments():
    tree = ast.parse(DAG_FILE.read_text())
    values = {}
    for node in tree.body:
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
            values[node.targets[0].id] = node.value
    return tree, values


def dbt_vars():
    return yaml.safe_load(DBT_PROJECT.read_text())["vars"]


def test_step_timeouts_match_the_dag():
    _, values = dag_assignments()
    dag = {ast.literal_eval(k): timedelta_minutes(v)
           for k, v in zip(values["STEP_TIMEOUTS"].keys, values["STEP_TIMEOUTS"].values)}
    assert dbt_vars()["step_timeout_minutes"] == dag


def test_default_and_run_timeouts_match_the_dag():
    _, values = dag_assignments()
    assert dbt_vars()["default_step_timeout_minutes"] == timedelta_minutes(values["DEFAULT_TASK_TIMEOUT"])
    assert dbt_vars()["dagrun_timeout_hours"] * 60 == timedelta_minutes(values["DAGRUN_TIMEOUT"])


def test_retry_delay_matches_the_dag():
    tree, _ = dag_assignments()
    delays = [timedelta_minutes(v) for node in ast.walk(tree) if isinstance(node, ast.Dict)
              for k, v in zip(node.keys, node.values)
              if isinstance(k, ast.Constant) and k.value == "retry_delay"]
    assert delays == [dbt_vars()["retry_delay_minutes"]]
