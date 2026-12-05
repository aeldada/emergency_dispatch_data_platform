"""Stage 11 unit tests T11-01 … T11-14 (pipeline health). Host pytest; no network, no server.

The upsert SQL of src/ops/run_log.py runs against an in-memory SQLite database that
stands in for Postgres (same INSERT … ON CONFLICT … DO UPDATE semantics); %s becomes ?.
The same statements are checked on Postgres separately (Stage 11 report, rolled back).
"""

import json
import sqlite3
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
import yaml

from src.ops import airflow_callbacks, dbt_results, jsonlog, run_log
from src.ops.context import StepContext, step_context

REPO = Path(__file__).resolve().parents[1]
T0 = datetime(2026, 12, 2, 14, 30, tzinfo=timezone.utc)
KEY = {"run_id": "manual__2026-12-02T14:30:00+00:00", "step": "ingest_police",
       "source": "police", "attempt": 1}


class SqliteConn:
    """DB-API wrapper: Postgres-style %s parameters and datetimes on SQLite."""

    def __init__(self, conn):
        self._conn = conn

    def cursor(self):
        conn = self._conn

        class Cursor:
            def execute(self, sql, params=()):
                params = [p.isoformat() if isinstance(p, datetime) else p for p in params]
                return conn.execute(sql.replace("%s", "?"), params)
        return Cursor()

    def commit(self):
        self._conn.commit()

    def close(self):
        pass                                # keep the in-memory database for the asserts


@pytest.fixture
def db():
    raw = sqlite3.connect(":memory:")
    raw.execute("ATTACH DATABASE ':memory:' AS ops")
    raw.execute(run_log.TABLE_DDL)
    return raw


@pytest.fixture
def log(db):
    return run_log.RunLog(connect=lambda: SqliteConn(db), ensure=None)


def rows(db):
    cur = db.execute("SELECT * FROM ops.run_log ORDER BY step, source, attempt")
    names = [c[0] for c in cur.description]
    return [dict(zip(names, r)) for r in cur.fetchall()]


def json_lines(capsys):
    return [json.loads(line) for line in capsys.readouterr().out.splitlines()
            if line.startswith("{")]


# ---- run log (H2, H3) -----------------------------------------------------------------

def test_t11_01_upsert_keeps_one_row_per_key(db, log):
    """Input: start, metrics, success for one key. Expected: exactly one row with all of it."""
    assert log.start_attempt(KEY, started_at=T0)
    assert log.record_metrics(KEY, rows_in=10, rows_out=10, api_calls=1,
                              watermark_before="a", watermark_after="b", source_run_id="R1")
    assert log.end_attempt(KEY, "success", started_at=T0, ended_at=T0 + timedelta(seconds=90))
    (row,) = rows(db)
    assert row["status"] == "success"
    assert row["duration_s"] == 90
    assert (row["rows_in"], row["rows_out"], row["api_calls"]) == (10, 10, 1)
    assert (row["watermark_before"], row["watermark_after"], row["source_run_id"]) == ("a", "b", "R1")
    assert row["error"] is None


def test_t11_02_retry_creates_second_row_and_keeps_attempt_1(db, log):
    """Input: attempt 1 retried with an error, attempt 2 succeeds.
    Expected: two rows; attempt 1 stays up_for_retry with its error and end time."""
    log.start_attempt(KEY, started_at=T0)
    log.end_attempt(KEY, "up_for_retry", started_at=T0, ended_at=T0 + timedelta(seconds=5),
                    error=RuntimeError("HTTP 503"))
    key2 = dict(KEY, attempt=2)
    log.start_attempt(key2, started_at=T0 + timedelta(minutes=2))
    log.end_attempt(key2, "success", started_at=T0 + timedelta(minutes=2),
                    ended_at=T0 + timedelta(minutes=3))
    first, second = rows(db)
    assert (first["attempt"], first["status"], first["error"]) == (1, "up_for_retry",
                                                                   "RuntimeError: HTTP 503")
    assert first["duration_s"] == 5
    assert (second["attempt"], second["status"], second["error"]) == (2, "success", None)


def test_t11_03_metric_writes_never_change_status(db, log):
    """Input: success, then a metrics write; a metrics write that names status.
    Expected: status stays success; status / ended_at keys are refused (ValueError)."""
    log.start_attempt(KEY, started_at=T0)
    log.end_attempt(KEY, "success", started_at=T0, ended_at=T0 + timedelta(seconds=1))
    log.record_metrics(KEY, rows_out=5)
    (row,) = rows(db)
    assert (row["status"], row["rows_out"]) == ("success", 5)
    for bad in ({"status": "failed"}, {"ended_at_utc": T0}, {"error": "x"}):
        with pytest.raises(ValueError):
            run_log.metrics_sql(KEY, bad)


def test_t11_04_metrics_before_status_and_lost_start(db, log):
    """Input: metrics first (row has no status), then only the end callback (start write lost).
    Expected: one row, metrics kept, status from the end callback, start time from it too."""
    log.record_metrics(KEY, rows_out=7)
    assert rows(db)[0]["status"] is None                  # metric-only row: no status
    log.end_attempt(KEY, "failed", started_at=T0, ended_at=T0 + timedelta(seconds=3),
                    error=ValueError("bad\nline"))
    (row,) = rows(db)
    assert (row["status"], row["rows_out"], row["duration_s"]) == ("failed", 7, 3)
    assert row["started_at_utc"] == T0.isoformat()
    assert row["error"] == "ValueError: bad line"          # one line


def test_t11_05_end_keeps_existing_start_time(db, log):
    """Input: start at T0, end callback with a different start. Expected: start stays T0."""
    log.start_attempt(KEY, started_at=T0)
    log.end_attempt(KEY, "success", started_at=T0 + timedelta(hours=1),
                    ended_at=T0 + timedelta(hours=2))
    assert rows(db)[0]["started_at_utc"] == T0.isoformat()


def test_t11_06_short_error_is_one_line_and_capped():
    """Input: a 2,000-character multi-line message. Expected: one line, 500 characters."""
    text = run_log.short_error(RuntimeError("x\n" * 1000))
    assert "\n" not in text and len(text) == run_log.ERROR_MAX_CHARS
    assert run_log.short_error(None) is None


# ---- JSON log lines (H4) ----------------------------------------------------------------

def test_t11_07_json_formatter_emits_required_fields(monkeypatch, capsys):
    """Input: an event inside an Airflow attempt with one extra field.
    Expected: one JSON line with ts, level, run_id, attempt, step, source, event, message + extra."""
    monkeypatch.setenv("PIPELINE_RUN_ID", "scheduled__2026-12-03T14:30:00+00:00")
    monkeypatch.setenv("PIPELINE_ATTEMPT", "2")
    monkeypatch.setenv("PIPELINE_STEP", "ingest_police")
    jsonlog.log_event("ingest_summary", "police: ingest done", source="police", rows_out=3)
    (line,) = json_lines(capsys)
    assert tuple(line)[:8] == jsonlog.REQUIRED_FIELDS
    assert line["run_id"] == "scheduled__2026-12-03T14:30:00+00:00"
    assert (line["attempt"], line["step"], line["source"]) == (2, "ingest_police", "police")
    assert (line["level"], line["event"], line["message"]) == ("INFO", "ingest_summary",
                                                               "police: ingest done")
    assert line["rows_out"] == 3
    assert line["ts"].endswith("Z")


def test_t11_08_extra_fields_never_overwrite_required_ones(monkeypatch, capsys):
    """Input: extra fields named 'ts' and 'run_id'. Expected: the real values are kept."""
    monkeypatch.delenv("PIPELINE_RUN_ID", raising=False)
    jsonlog.log_event("e", "m", level="ERROR", ts="fake", run_id="fake")
    (line,) = json_lines(capsys)
    assert line["level"] == "ERROR" and line["run_id"] is None and line["ts"] != "fake"


# ---- X1 and manual runs ----------------------------------------------------------------

def test_t11_09_failing_db_write_logs_one_error_line_and_continues(monkeypatch, capsys):
    """Input: the connection raises. Expected: no exception, False returned, exactly one
    JSON error line 'run_log write failed' with the reason; the caller's next line runs."""
    monkeypatch.setenv("PIPELINE_RUN_ID", "r1")
    monkeypatch.setenv("PIPELINE_ATTEMPT", "1")
    monkeypatch.setenv("PIPELINE_STEP", "load_to_postgres")
    calls = []

    def broken_connect():
        calls.append(1)
        raise OSError("connection refused")

    broken = run_log.RunLog(connect=broken_connect)
    assert run_log.record_step_metrics("police", run_log=broken, rows_out=1) is False
    continued = True                                   # task code goes on
    errors = [l for l in json_lines(capsys) if l["level"] == "ERROR"]
    assert continued and len(calls) == 1               # no retry loop
    assert len(errors) == 1
    assert errors[0]["message"] == "run_log write failed"
    assert errors[0]["event"] == "run_log_write_failed"
    assert errors[0]["reason"] == "OSError: connection refused"
    assert errors[0]["key"]["step"] == "load_to_postgres"


def test_t11_10_manual_run_writes_no_run_log_row(monkeypatch):
    """Input: no PIPELINE_RUN_ID (run by hand). Expected: nothing written, no connection."""
    for name in ("PIPELINE_RUN_ID", "PIPELINE_ATTEMPT", "PIPELINE_STEP"):
        monkeypatch.delenv(name, raising=False)
    never = run_log.RunLog(connect=lambda: pytest.fail("must not connect"))
    assert step_context() == StepContext(None, None, None)
    assert run_log.record_step_metrics("police", run_log=never, rows_out=1) is False


# ---- Airflow callbacks (H3) -----------------------------------------------------------

class FakeTI:
    def __init__(self, try_number):
        self.task_id, self.run_id, self.try_number, self.start_date = "ingest_police", "r9", try_number, T0


class RecordingRunLog:
    def __init__(self):
        self.calls = []

    def start_attempt(self, key, started_at=None):
        self.calls.append(("start", key, started_at))

    def end_attempt(self, key, status, started_at=None, ended_at=None, error=None):
        self.calls.append(("end", key, status, error))


def test_t11_11_callbacks_write_the_attempt_lifecycle():
    """Input: execute / retry (attempt 1) and execute / success (attempt 2) callbacks.
    Expected: key = (run_id, task_id, source, try_number); statuses running → up_for_retry,
    running → success; the retry carries the exception, success none."""
    rec = RecordingRunLog()
    cbs = {k: airflow_callbacks.RunLogCallback(k, "police", run_log=rec)
           for k in airflow_callbacks.STATUS_BY_KIND}
    error = RuntimeError("boom")
    cbs["on_execute_callback"]({"ti": FakeTI(1), "run_id": "r9"})
    cbs["on_retry_callback"]({"ti": FakeTI(1), "run_id": "r9", "exception": error})
    cbs["on_execute_callback"]({"ti": FakeTI(2), "run_id": "r9"})
    cbs["on_success_callback"]({"ti": FakeTI(2), "run_id": "r9", "exception": None})
    key1 = {"run_id": "r9", "step": "ingest_police", "source": "police", "attempt": 1}
    key2 = dict(key1, attempt=2)
    assert rec.calls == [("start", key1, T0), ("end", key1, "up_for_retry", error),
                         ("start", key2, T0), ("end", key2, "success", None)]
    kwargs = airflow_callbacks.run_log_callbacks()
    assert set(kwargs) == set(airflow_callbacks.STATUS_BY_KIND)
    assert all(cb[0].source == "all" for cb in kwargs.values())


# ---- dbt results collector (decisions 1, 5) ------------------------------------------

def run_results(generated_at, results):
    return {"metadata": {"generated_at": generated_at}, "elapsed_time": 12.3, "results": results}


def node(uid, status, rows=None, failures=None):
    return {"unique_id": uid, "status": status, "failures": failures,
            "adapter_response": {"rows_affected": rows} if rows is not None else {}}


BUILD = [
    node("seed.p.area", "success", 42),
    node("model.p.fct_fire_call", "success", 1000),
    node("model.p.fire_ems_quarantine", "success", 30),
    node("model.p.pipeline_health", "success", -1),       # views report no row count
    node("test.p.not_null_x", "pass", 1, 0),
    node("test.p.some_check", "warn", 1, 4),
]
MANIFEST = {"nodes": {"model.p.fire_ems_quarantine": {"schema": "quarantine", "config": {"schema": "quarantine"}},
                      "model.p.fct_fire_call": {"schema": "gold", "config": {"schema": "gold"}}}}


def write_target(tmp_path, results=BUILD, generated="2026-12-02T15:00:00Z"):
    (tmp_path / "run_results.json").write_text(json.dumps(run_results(generated, results)))
    (tmp_path / "manifest.json").write_text(json.dumps(MANIFEST))
    return tmp_path


class MetricsSpy:
    def __init__(self):
        self.metrics = []

    def record_metrics(self, key, **metrics):
        self.metrics.append((key, metrics))
        return True


def started(iso):
    return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()


def test_t11_12_build_metrics_and_counts(tmp_path, monkeypatch, capsys):
    """Input: dbt build results (seed 42, model 1000, quarantine 30, a view, a warn test).
    Expected: rows_out 1042, rows_rejected 30 on the dbt_build 'all' row; counts in the
    JSON line only."""
    monkeypatch.setenv("PIPELINE_RUN_ID", "r1")
    monkeypatch.setenv("PIPELINE_ATTEMPT", "1")
    monkeypatch.setenv("PIPELINE_STEP", "dbt_build")
    spy = MetricsSpy()
    summary = dbt_results.collect_run_results("build", write_target(tmp_path),
                                              started("2026-12-02T14:59:00Z"), run_log=spy)
    assert (summary["rows_out"], summary["rows_rejected"]) == (1042, 30)
    assert spy.metrics == [({"run_id": "r1", "step": "dbt_build", "source": "all", "attempt": 1},
                            {"rows_out": 1042, "rows_rejected": 30})]
    (line,) = json_lines(capsys)
    assert line["event"] == "dbt_build_results"
    assert line["counts"] == {"model_success": 3, "seed_success": 1, "test_pass": 1, "test_warn": 1}
    assert line["problems"] == ["warn: some_check"]


def test_t11_13_test_kind_writes_no_metrics_and_stale_file_is_ignored(tmp_path, monkeypatch, capsys):
    """Input: (a) dbt test results → counts only, no run-log metrics (decision 5);
    (b) results generated before --started-at → nothing collected, one warning line."""
    monkeypatch.setenv("PIPELINE_RUN_ID", "r1")
    monkeypatch.setenv("PIPELINE_ATTEMPT", "1")
    monkeypatch.setenv("PIPELINE_STEP", "dbt_bronze_checks")
    spy = MetricsSpy()
    target = write_target(tmp_path, [node("test.p.bronze_positions_are_unique", "pass", 1, 0)])
    assert dbt_results.collect_run_results("test", target, started("2026-12-02T14:59:00Z"),
                                           run_log=spy)["counts"] == {"test_pass": 1}
    assert spy.metrics == []
    capsys.readouterr()
    assert dbt_results.collect_run_results("build", target, started("2026-12-02T15:01:00Z"),
                                           run_log=spy) is None
    (line,) = json_lines(capsys)
    assert (line["event"], line["level"]) == ("dbt_results_stale", "WARNING")
    assert spy.metrics == []


def test_t11_14_collector_always_exits_0(tmp_path, capsys):
    """Input: a broken run_results.json. Expected: exit code 0 and one JSON error line (X1)."""
    (tmp_path / "run_results.json").write_text("{not json")
    assert dbt_results.main(["--kind", "build", "--target-path", str(tmp_path)]) == 0
    (line,) = json_lines(capsys)
    assert (line["event"], line["level"]) == ("dbt_results_failed", "ERROR")


def test_t11_17_freshness_lines(tmp_path, capsys):
    """Input: sources.json with a pass and a warn. Expected: one line per table + a summary."""
    (tmp_path / "sources.json").write_text(json.dumps({
        "metadata": {"generated_at": "2026-12-02T15:00:00Z"},
        "results": [
            {"unique_id": "source.p.bronze.police_raw", "status": "pass",
             "max_loaded_at": "2026-12-02T14:30:08Z", "max_loaded_at_time_ago_in_s": 1800},
            {"unique_id": "source.p.bronze.weather_forecast_raw", "status": "warn",
             "max_loaded_at": "2026-12-01T14:30:08Z", "max_loaded_at_time_ago_in_s": 88200},
        ]}))
    assert dbt_results.collect_freshness(tmp_path, started("2026-12-02T14:59:00Z")) == {"pass": 1, "warn": 1}
    lines = json_lines(capsys)
    assert [(l["source"], l["status"], l["age_hours"]) for l in lines[:2]] == [
        ("police_raw", "pass", 0.5), ("weather_forecast_raw", "warn", 24.5)]
    assert lines[1]["level"] == "WARNING"
    assert lines[2]["event"] == "source_freshness_summary"


# ---- dbt configuration (H5) -----------------------------------------------------------

def test_t11_18_source_freshness_thresholds_are_the_approved_ones():
    """Expected: warn_after 2 days (fire_ems, police), 1 day (weather), no error_after,
    loaded_at_field loaded_at; var freshness_warn_after_hours gives the same hours."""
    src = yaml.safe_load((REPO / "dbt/models/bronze/sources.yml").read_text())["sources"][0]
    tables = {t["name"]: t.get("config", {}) for t in src["tables"]}
    approved = {"fire_ems_raw": 2, "police_raw": 2, "weather_history_raw": 1, "weather_forecast_raw": 1}
    for table, days in approved.items():
        cfg = tables[table]
        assert cfg["loaded_at_field"] == "loaded_at", table
        assert cfg["freshness"] == {"warn_after": {"count": days, "period": "day"}}, table
    assert "freshness" not in tables["loaded_files"]
    hours = yaml.safe_load((REPO / "dbt/dbt_project.yml").read_text())["vars"]["freshness_warn_after_hours"]
    assert hours == {t.removesuffix("_raw"): d * 24 for t, d in approved.items()}


def test_t11_19_health_view_is_a_view_and_run_log_is_only_a_source():
    """Expected: models/ops materialized as view in schema ops; no model named run_log (H1)."""
    ops = yaml.safe_load((REPO / "dbt/dbt_project.yml").read_text())["models"]["emergency_dispatch"]["ops"]
    assert ops == {"+schema": "ops", "+materialized": "view"}
    assert not list((REPO / "dbt/models").rglob("run_log.sql"))
    src = yaml.safe_load((REPO / "dbt/models/ops/sources.yml").read_text())["sources"][0]
    cols = {c["name"]: c.get("data_tests", []) for c in src["tables"][0]["columns"]}
    assert all(cols[k] == ["not_null"] for k in run_log.KEY_COLUMNS)
