"""Collect dbt results right after a dbt call.

Runs inside the same Airflow task, directly after the dbt command, before the next dbt
call can overwrite target/run_results.json. The task returns dbt's exit code; this
collector always exits 0, so it can never change the task result.

  --kind test       dbt test (dbt_bronze_checks): JSON line with pass/warn/fail/error
                    counts, and one ops.dbt_node_result row per test.
  --kind build      dbt build (dbt_build): the same, one row per model, seed and test;
                    then the newest event hour per source (src/ops/event_hours.py).
  --kind counts     the run counts call inside dbt_build (dbt build --select
                    pipeline_run_row_count, after the main build's collector): node rows
                    under step '<task>_counts' (dbt_build_counts), so a counts failure is
                    never counted as a failure of the main build. No event hours.
  --kind freshness  dbt source freshness: one JSON line per source table (status, age)
                    and one summary line. JSON log only.
The dbt steps write no row counts to ops.run_log: a sum over all models means nothing.
Rows are written only inside an Airflow attempt (PIPELINE_RUN_ID set).

--started-at: Unix time taken just before the dbt call. A results file whose
metadata.generated_at is older than that was written by an earlier call (dbt stopped
before writing): nothing is collected.

Usage (from the DAG):
  python -m src.ops.dbt_results --kind build --target-path dbt/target --started-at 1764700000
"""

import argparse
import json
import sys
from collections import Counter
from datetime import datetime
from pathlib import Path

from src.ops.event_hours import record_event_hours
from src.ops.jsonlog import log_event
from src.ops.run_log import ALL, RunLog, airflow_key, short_error, utc_now

MAX_LISTED = 20
# Step label of the run counts call's node rows (task_id + suffix): kept apart from the
# main build's rows, which pipeline_health counts as the dbt_build result.
COUNTS_STEP_SUFFIX = "_counts"
PROBLEM_STATUSES = ("fail", "error", "runtime error", "warn")


def _load(path, started_at):
    """Parsed JSON, or None (with one JSON warning line) if missing or stale."""
    path = Path(path)
    if not path.exists():
        log_event("dbt_results_missing", f"{path.name} not found; nothing collected",
                  level="WARNING", source=ALL, file=str(path))
        return None
    data = json.loads(path.read_text())
    # dbt's own write time (same container clock as --started-at; file mtimes on the
    # mounted folder come from the host and may be skewed)
    generated = (data.get("metadata") or {}).get("generated_at")
    if started_at is not None and (generated is None or _parse_time(generated).timestamp() < started_at):
        log_event("dbt_results_stale", f"{path.name} is older than this dbt call; nothing collected",
                  level="WARNING", source=ALL, file=str(path), generated_at=generated)
        return None
    return data


def _parse_time(iso_text):
    """dbt's generated_at ('2026-12-02T14:49:28.352335Z') → aware datetime."""
    return datetime.fromisoformat(iso_text.replace("Z", "+00:00"))


def summarize_run_results(run_results):
    """Counts per resource type and status, and the failing or warning nodes."""
    counts = Counter()
    problems = []
    for result in run_results.get("results", []):
        uid = result["unique_id"]
        kind = uid.split(".", 1)[0]
        counts[f"{kind}_{result['status']}"] += 1
        if result["status"] in PROBLEM_STATUSES:
            problems.append(f"{result['status']}: {node_name(uid)}")
    return {
        "counts": dict(sorted(counts.items())),
        "problems": problems[:MAX_LISTED],
        "problems_total": len(problems),
        "elapsed_s": round(run_results.get("elapsed_time", 0.0), 1),
    }


def node_name(unique_id):
    """'test.project.not_null_x.ab12cd' → 'not_null_x'; 'model.project.fct_x' → 'fct_x'."""
    parts = unique_id.split(".")
    return parts[2] if len(parts) > 2 else parts[-1]


def node_result_rows(run_results, recorded_at):
    """One ops.dbt_node_result row (without run_id, step, attempt) per dbt result."""
    metadata = run_results.get("metadata") or {}
    generated = metadata.get("generated_at")
    rows = []
    for result in run_results.get("results", []):
        uid = result["unique_id"]
        affected = (result.get("adapter_response") or {}).get("rows_affected")
        failures = result.get("failures")
        elapsed = result.get("execution_time")
        rows.append({
            "unique_id": uid,
            "resource_type": uid.split(".", 1)[0],
            "name": node_name(uid),
            "status": result["status"],
            "failures": failures if isinstance(failures, int) else None,
            # views and tests report -1 or nothing: no row count
            "rows_affected": affected if isinstance(affected, int) and affected >= 0 else None,
            "execution_time_s": round(elapsed, 3) if isinstance(elapsed, (int, float)) else None,
            "message": short_error(result.get("message")),
            "dbt_invocation_id": metadata.get("invocation_id"),
            "generated_at_utc": _parse_time(generated) if generated else None,
            "recorded_at_utc": recorded_at,
        })
    return rows


def collect_run_results(kind, target_path, started_at=None, run_log=None, ctx=None):
    run_results = _load(Path(target_path) / "run_results.json", started_at)
    if run_results is None:
        return None
    summary = summarize_run_results(run_results)
    log_event(f"dbt_{kind}_results", f"dbt {kind}: {summary['counts']}", source=ALL, **summary)
    key = airflow_key(ALL, ctx)
    if key is not None and kind == "counts":
        key = dict(key, step=key["step"] + COUNTS_STEP_SUFFIX)
    if key is not None:
        (run_log or RunLog()).record_dbt_node_results(key, node_result_rows(run_results, utc_now()))
    return summary


def collect_freshness(target_path, started_at=None):
    sources = _load(Path(target_path) / "sources.json", started_at)
    if sources is None:
        return None
    counts = Counter()
    for result in sources.get("results", []):
        status = result.get("status")
        counts[status] += 1
        table = result["unique_id"].split(".")[-1]
        age = result.get("max_loaded_at_time_ago_in_s")
        log_event("source_freshness", f"{table}: {status}",
                  level="WARNING" if status != "pass" else "INFO", source=table,
                  status=status, max_loaded_at=result.get("max_loaded_at"),
                  age_hours=round(age / 3600, 2) if isinstance(age, (int, float)) else None)
    log_event("source_freshness_summary", f"dbt source freshness: {dict(counts)}",
              source=ALL, counts=dict(sorted(counts.items())))
    return dict(counts)


def _guarded(what, action):
    """Run one collection; an error becomes one JSON error line, never an exception."""
    try:
        action()
    except Exception as error:
        log_event("dbt_results_failed", f"{what} could not be collected", level="ERROR",
                  source=ALL, reason=short_error(error))


def main(argv=None):
    parser = argparse.ArgumentParser(description="Collect dbt results into JSON logs and the ops tables")
    parser.add_argument("--kind", choices=("test", "build", "counts", "freshness"), required=True)
    parser.add_argument("--target-path", default="dbt/target")
    parser.add_argument("--started-at", type=float, default=None)
    args = parser.parse_args(argv)
    if args.kind == "freshness":
        _guarded("dbt results", lambda: collect_freshness(args.target_path, args.started_at))
    else:
        _guarded("dbt results",
                 lambda: collect_run_results(args.kind, args.target_path, args.started_at))
    if args.kind == "build":
        _guarded("event hours", record_event_hours)
    return 0


if __name__ == "__main__":
    sys.exit(main())
