"""Collect dbt results right after a dbt call (Stage 11, X3; owner decisions 1, 2, 5).

Runs inside the same Airflow task, directly after the dbt command, before the next dbt
call can overwrite target/run_results.json. The task returns dbt's exit code; this
collector always exits 0, so it can never change the task result (X1).

  --kind test       dbt test (dbt_bronze_checks): JSON line with pass/warn/fail/error counts.
  --kind build      dbt build (dbt_build): JSON line with counts, plus run-log metrics:
                    rows_out = rows affected by models and seeds (quarantine excluded),
                    rows_rejected = rows affected by the quarantine models.
  --kind freshness  dbt source freshness: one JSON line per source table (status, age)
                    and one summary line. Warn only; nothing written to the run log.
Counts go to the JSON log only (owner decision 5); dbt_bronze_checks writes no metrics.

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

from src.ops.jsonlog import log_event
from src.ops.run_log import ALL, record_step_metrics

MAX_LISTED = 20
QUARANTINE_SCHEMA = "quarantine"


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
    if started_at is not None and (generated is None or _epoch(generated) < started_at):
        log_event("dbt_results_stale", f"{path.name} is older than this dbt call; nothing collected",
                  level="WARNING", source=ALL, file=str(path), generated_at=generated)
        return None
    return data


def _epoch(iso_text):
    """dbt's generated_at ('2026-12-02T14:49:28.352335Z') → Unix time."""
    return datetime.fromisoformat(iso_text.replace("Z", "+00:00")).timestamp()


def _quarantine_ids(manifest):
    nodes = (manifest or {}).get("nodes", {})
    return {uid for uid, node in nodes.items()
            if (node.get("config") or {}).get("schema") == QUARANTINE_SCHEMA
            or node.get("schema") == QUARANTINE_SCHEMA}


def summarize_run_results(run_results, manifest=None):
    """Counts per resource type and status, failing nodes, and the build metrics."""
    counts = Counter()
    problems = []
    rows_out = rows_rejected = 0
    quarantine = _quarantine_ids(manifest)
    for result in run_results.get("results", []):
        uid = result["unique_id"]
        kind = uid.split(".", 1)[0]
        counts[f"{kind}_{result['status']}"] += 1
        if result["status"] in ("fail", "error", "runtime error", "warn"):
            problems.append(f"{result['status']}: {uid.split('.')[-1]}")
        if kind in ("model", "seed"):
            affected = (result.get("adapter_response") or {}).get("rows_affected")
            if isinstance(affected, int) and affected >= 0:
                if uid in quarantine or (not quarantine and uid.endswith("_quarantine")):
                    rows_rejected += affected
                else:
                    rows_out += affected
    return {
        "counts": dict(sorted(counts.items())),
        "problems": problems[:MAX_LISTED],
        "problems_total": len(problems),
        "rows_out": rows_out,
        "rows_rejected": rows_rejected,
        "elapsed_s": round(run_results.get("elapsed_time", 0.0), 1),
    }


def collect_run_results(kind, target_path, started_at=None, run_log=None):
    run_results = _load(Path(target_path) / "run_results.json", started_at)
    if run_results is None:
        return None
    manifest_path = Path(target_path) / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if kind == "build" and manifest_path.exists() else None
    summary = summarize_run_results(run_results, manifest)
    fields = {"counts": summary["counts"], "problems": summary["problems"],
              "problems_total": summary["problems_total"], "elapsed_s": summary["elapsed_s"]}
    if kind == "build":
        fields.update(rows_out=summary["rows_out"], rows_rejected=summary["rows_rejected"])
    log_event(f"dbt_{kind}_results", f"dbt {kind}: {summary['counts']}", source=ALL, **fields)
    if kind == "build":
        record_step_metrics(ALL, run_log=run_log, rows_out=summary["rows_out"],
                            rows_rejected=summary["rows_rejected"])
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


def main(argv=None):
    parser = argparse.ArgumentParser(description="Collect dbt results into JSON logs and the run log")
    parser.add_argument("--kind", choices=("test", "build", "freshness"), required=True)
    parser.add_argument("--target-path", default="dbt/target")
    parser.add_argument("--started-at", type=float, default=None)
    args = parser.parse_args(argv)
    try:
        if args.kind == "freshness":
            collect_freshness(args.target_path, args.started_at)
        else:
            collect_run_results(args.kind, args.target_path, args.started_at)
    except Exception as error:                      # X1: never change the task result
        log_event("dbt_results_failed", "dbt results could not be collected", level="ERROR",
                  source=ALL, reason=f"{type(error).__name__}: {error}"[:500])
    return 0


if __name__ == "__main__":
    sys.exit(main())
