"""Unit tests of the pipeline health code in src/ops. Host pytest; no network, no server.

The SQL of src/ops/run_log.py runs against an in-memory SQLite database that stands in
for Postgres (same INSERT … ON CONFLICT … DO UPDATE and UPDATE … CASE semantics); %s
becomes ?. The same statements run on Postgres in the live checks.
"""

import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
import yaml

from src.ops import airflow_callbacks, dbt_results, event_hours, jsonlog, run_log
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
    for ddl in run_log.TABLE_DDLS:
        raw.execute(ddl)
    return raw


@pytest.fixture
def log(db):
    return run_log.RunLog(connect=lambda: SqliteConn(db), ensure=None)


def rows(db, table="ops.run_log", order="step, source, attempt"):
    cur = db.execute(f"SELECT * FROM {table} ORDER BY {order}")
    names = [c[0] for c in cur.description]
    return [dict(zip(names, r)) for r in cur.fetchall()]


def json_lines(capsys):
    return [json.loads(line) for line in capsys.readouterr().out.splitlines()
            if line.startswith("{")]


# ---- run log ------------------------------------------------------------------------

def test_upsert_keeps_one_row_per_key(db, log):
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


def test_retry_creates_second_row_and_keeps_attempt_1(db, log):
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


def test_metric_writes_never_change_status(db, log):
    """Input: success, then a metrics write; metrics writes that name status or error, and
    time columns on the task row. Expected: status stays success; those are refused."""
    log.start_attempt(KEY, started_at=T0)
    log.end_attempt(KEY, "success", started_at=T0, ended_at=T0 + timedelta(seconds=1))
    log.record_metrics(KEY, rows_out=5)
    (row,) = rows(db)
    assert (row["status"], row["rows_out"]) == ("success", 5)
    for bad in ({"status": "failed"}, {"error": "x"}):
        with pytest.raises(ValueError):
            run_log.metrics_sql(KEY, bad)
    task_row = dict(KEY, source=run_log.ALL)
    for bad in ({"started_at_utc": T0}, {"ended_at_utc": T0}, {"duration_s": 1.0}):
        with pytest.raises(ValueError):                    # the task row's times are the callbacks'
            run_log.metrics_sql(task_row, bad)


def test_schema_warnings_are_written_only_on_a_source_row(db, log):
    """Input: an ingest step writes schema_warnings to its source row; the same column on
    the task row. Expected: stored on the source row; refused on the task row; the column
    is also added to an existing table (ALTER … ADD COLUMN IF NOT EXISTS)."""
    log.record_metrics(KEY, rows_out=3, schema_warnings="2026-11-29: added: new_field")
    (row,) = rows(db)
    assert (row["rows_out"], row["schema_warnings"]) == (3, "2026-11-29: added: new_field")
    with pytest.raises(ValueError):
        run_log.metrics_sql(dict(KEY, source=run_log.ALL), {"schema_warnings": "x"})
    assert run_log.ADD_COLUMN_DDLS == (
        "ALTER TABLE ops.run_log ADD COLUMN IF NOT EXISTS schema_warnings text",)


def test_metrics_before_status_and_lost_start(db, log):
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


def test_end_keeps_existing_start_time(db, log):
    """Input: start at T0, end callback with a different start. Expected: start stays T0."""
    log.start_attempt(KEY, started_at=T0)
    log.end_attempt(KEY, "success", started_at=T0 + timedelta(hours=1),
                    ended_at=T0 + timedelta(hours=2))
    assert rows(db)[0]["started_at_utc"] == T0.isoformat()


def test_short_error_is_one_line_and_capped():
    """Input: a 2,000-character multi-line message. Expected: one line, 500 characters."""
    text = run_log.short_error(RuntimeError("x\n" * 1000))
    assert "\n" not in text and len(text) == run_log.ERROR_MAX_CHARS
    assert run_log.short_error(None) is None


# ---- JSON log lines -------------------------------------------------------------------

def test_json_formatter_emits_required_fields(monkeypatch, capsys):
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


def test_extra_fields_never_overwrite_required_ones(monkeypatch, capsys):
    """Input: extra fields named 'ts' and 'run_id'. Expected: the real values are kept."""
    monkeypatch.delenv("PIPELINE_RUN_ID", raising=False)
    jsonlog.log_event("e", "m", level="ERROR", ts="fake", run_id="fake")
    (line,) = json_lines(capsys)
    assert line["level"] == "ERROR" and line["run_id"] is None and line["ts"] != "fake"


# ---- failed writes and manual runs -----------------------------------------------------

def test_failing_db_write_logs_one_error_line_and_continues(monkeypatch, capsys):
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


def test_manual_run_writes_no_run_log_row(monkeypatch):
    """Input: no PIPELINE_RUN_ID (run by hand). Expected: nothing written, no connection."""
    for name in ("PIPELINE_RUN_ID", "PIPELINE_ATTEMPT", "PIPELINE_STEP"):
        monkeypatch.delenv(name, raising=False)
    never = run_log.RunLog(connect=lambda: pytest.fail("must not connect"))
    assert step_context() == StepContext(None, None, None)
    assert run_log.record_step_metrics("police", run_log=never, rows_out=1) is False


# ---- Airflow callbacks ----------------------------------------------------------------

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


def test_callbacks_write_the_attempt_lifecycle():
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


# ---- per-source rows: own times, status at task end -----------------------------------

LOAD_TASK = {"run_id": "r1", "step": "load_to_postgres", "source": run_log.ALL, "attempt": 1}


def source_key(source, attempt=1):
    return dict(LOAD_TASK, source=source, attempt=attempt)


def load_source_rows(log, finished, cut_off):
    """Loader writes: each source's start; an end time only for the finished ones."""
    for i, source in enumerate(finished + cut_off):
        start = T0 + timedelta(seconds=10 * i)
        log.record_metrics(source_key(source), started_at_utc=start)
        if source in finished:
            log.record_metrics(source_key(source), rows_out=5, ended_at_utc=start + timedelta(seconds=4),
                               duration_s=4.0)


def by_source(db):
    return {r["source"]: r for r in rows(db) if r["step"] == "load_to_postgres"}


def test_loader_per_source_rows_get_times_and_status(db, log):
    """Input: task start, four sources finished, task success.
    Expected: every per-source row has its own start, end, duration and status success."""
    log.start_attempt(LOAD_TASK, started_at=T0)
    load_source_rows(log, ["fire_ems", "police", "weather_history", "weather_forecast"], [])
    assert all(r["status"] is None for s, r in by_source(db).items() if s != "all")  # running
    log.end_attempt(LOAD_TASK, "success", started_at=T0, ended_at=T0 + timedelta(minutes=1))
    got = by_source(db)
    for source in ("fire_ems", "police", "weather_history", "weather_forecast"):
        row = got[source]
        assert (row["status"], row["duration_s"], row["rows_out"], row["error"]) == ("success", 4.0, 5, None)
        assert row["started_at_utc"] and row["ended_at_utc"]
    assert got["fire_ems"]["started_at_utc"] != got["police"]["started_at_utc"]   # own times
    assert got["all"]["status"] == "success"


def test_loader_failed_source_gets_failed_status(db, log):
    """Input: fire_ems finished, police started and cut off; task fails.
    Expected: fire_ems success without error; police failed with the task's error and no end;
    sources never reached have no row."""
    log.start_attempt(LOAD_TASK, started_at=T0)
    load_source_rows(log, ["fire_ems"], ["police"])
    log.end_attempt(LOAD_TASK, "failed", started_at=T0, ended_at=T0 + timedelta(minutes=1),
                    error=RuntimeError("Bash command failed"))
    got = by_source(db)
    assert set(got) == {"all", "fire_ems", "police"}
    assert (got["fire_ems"]["status"], got["fire_ems"]["error"]) == ("success", None)
    assert (got["police"]["status"], got["police"]["error"]) == ("failed", "RuntimeError: Bash command failed")
    assert got["police"]["ended_at_utc"] is None and got["police"]["started_at_utc"]


def test_retry_closes_only_its_own_attempt(db, log):
    """Input: attempt 1 fails with police cut off; attempt 2 finishes every source.
    Expected: attempt 1 rows keep failed; attempt 2 rows success; other steps untouched."""
    log.start_attempt(KEY, started_at=T0)                  # an ingest row of the same run
    log.start_attempt(LOAD_TASK, started_at=T0)
    load_source_rows(log, [], ["police"])
    log.end_attempt(LOAD_TASK, "up_for_retry", started_at=T0, ended_at=T0 + timedelta(seconds=30),
                    error=RuntimeError("x"))
    task2 = dict(LOAD_TASK, attempt=2)
    log.start_attempt(task2, started_at=T0 + timedelta(minutes=2))
    log.record_metrics(source_key("police", 2), started_at_utc=T0 + timedelta(minutes=2))
    log.record_metrics(source_key("police", 2), ended_at_utc=T0 + timedelta(minutes=3))
    log.end_attempt(task2, "success", started_at=T0, ended_at=T0 + timedelta(minutes=3))
    police = [(r["attempt"], r["status"]) for r in rows(db)
              if r["step"] == "load_to_postgres" and r["source"] == "police"]
    assert police == [(1, "up_for_retry"), (2, "success")]
    assert [r["status"] for r in rows(db) if r["step"] == "ingest_police"] == ["running"]


def test_close_source_rows_only_for_the_task_row():
    """Expected: an ingest task's callback (source police) never updates other rows."""
    assert run_log.close_source_rows_sql(KEY, "failed") is None
    sql, params = run_log.close_source_rows_sql(LOAD_TASK, "failed", RuntimeError("e"))
    assert sql.startswith("UPDATE ops.run_log SET")
    assert params == ["success", "failed", "RuntimeError: e", "r1", "load_to_postgres", 1, "all"]


# ---- dbt results collector -----------------------------------------------------------

def run_results(generated_at, results):
    return {"metadata": {"generated_at": generated_at, "invocation_id": "inv-1"},
            "elapsed_time": 12.3, "results": results}


def node(uid, status, rows=None, failures=None, message=None, seconds=1.5):
    return {"unique_id": uid, "status": status, "failures": failures, "message": message,
            "execution_time": seconds,
            "adapter_response": {"rows_affected": rows} if rows is not None else {}}


BUILD = [
    node("seed.p.area", "success", 42, message="INSERT 42"),
    node("model.p.fct_fire_call", "success", 1000, message="SELECT 1000"),
    node("model.p.fire_ems_quarantine", "error", message="relation does not exist\nLINE 3"),
    node("model.p.pipeline_health", "skipped", -1),        # views report no row count
    node("test.p.not_null_x.ab12cd34ef", "pass", 1, 0),
    node("test.p.some_check", "warn", 1, 4),
    node("test.p.accepted_values_y.0f9e8d7c6b", "fail", 1, 3, message="Got 3 results"),
]


def write_target(tmp_path, results=BUILD, generated="2026-12-02T15:00:00Z"):
    (tmp_path / "run_results.json").write_text(json.dumps(run_results(generated, results)))
    return tmp_path


def in_airflow(monkeypatch, step, attempt="1"):
    monkeypatch.setenv("PIPELINE_RUN_ID", "r1")
    monkeypatch.setenv("PIPELINE_ATTEMPT", attempt)
    monkeypatch.setenv("PIPELINE_STEP", step)


def started(iso):
    return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()


def node_rows(db):
    return rows(db, "ops.dbt_node_result", "step, attempt, unique_id")


def test_dbt_node_results_one_row_per_node(tmp_path, monkeypatch, capsys, db, log):
    """Input: dbt build results with a seed, models (success, error, skipped) and tests
    (pass, warn, fail). Expected: one ops.dbt_node_result row per node keyed to run, step
    and attempt, with status, failures, rows, one-line message; counts in the JSON line."""
    in_airflow(monkeypatch, "dbt_build")
    summary = dbt_results.collect_run_results("build", write_target(tmp_path),
                                              started("2026-12-02T14:59:00Z"), run_log=log)
    got = {r["unique_id"]: r for r in node_rows(db)}
    assert len(got) == len(BUILD)
    assert {(r["run_id"], r["step"], r["attempt"]) for r in got.values()} == {("r1", "dbt_build", 1)}
    seed = got["seed.p.area"]
    assert (seed["resource_type"], seed["name"], seed["status"], seed["rows_affected"]) == (
        "seed", "area", "success", 42)
    assert (seed["dbt_invocation_id"], seed["execution_time_s"]) == ("inv-1", 1.5)
    assert seed["generated_at_utc"].startswith("2026-12-02T15:00:00")
    assert got["model.p.pipeline_health"]["rows_affected"] is None
    assert got["model.p.fire_ems_quarantine"]["message"] == "relation does not exist LINE 3"
    assert got["test.p.not_null_x.ab12cd34ef"]["name"] == "not_null_x"
    (line,) = json_lines(capsys)
    assert line["event"] == "dbt_build_results"
    assert line["counts"] == {"model_error": 1, "model_skipped": 1, "model_success": 1,
                              "seed_success": 1, "test_fail": 1, "test_pass": 1, "test_warn": 1}
    assert summary["problems_total"] == 3


def test_failed_dbt_test_is_stored(tmp_path, monkeypatch, db, log):
    """Input: dbt test (dbt_bronze_checks) with one failing test (3 rows).
    Expected: its row has status fail, failures 3 and dbt's message."""
    in_airflow(monkeypatch, "dbt_bronze_checks")
    target = write_target(tmp_path, [node("test.p.bronze_positions_are_unique", "fail", 1, 3,
                                          message="Got 3 results, configured to fail if != 0")])
    dbt_results.collect_run_results("test", target, started("2026-12-02T14:59:00Z"), run_log=log)
    (row,) = node_rows(db)
    assert (row["step"], row["status"], row["failures"]) == ("dbt_bronze_checks", "fail", 3)
    assert row["message"] == "Got 3 results, configured to fail if != 0"


def test_dbt_steps_leave_rows_out_null(tmp_path, monkeypatch, db, log):
    """Input: dbt build results with rows_affected on models and seeds.
    Expected: nothing written to ops.run_log (rows_out and rows_rejected stay NULL)."""
    in_airflow(monkeypatch, "dbt_build")
    log.start_attempt({"run_id": "r1", "step": "dbt_build", "source": "all", "attempt": 1}, T0)
    dbt_results.collect_run_results("build", write_target(tmp_path), None, run_log=log)
    (row,) = rows(db)
    assert (row["rows_out"], row["rows_rejected"], row["status"]) == (None, None, "running")


def test_rerun_of_same_attempt_replaces_rows_and_retry_adds_rows(tmp_path, monkeypatch, db, log):
    """Input: the same results collected twice for attempt 1, then once for attempt 2.
    Expected: no duplicates; attempt 1 and attempt 2 each have one row per node."""
    target = write_target(tmp_path)
    in_airflow(monkeypatch, "dbt_build")
    dbt_results.collect_run_results("build", target, None, run_log=log)
    dbt_results.collect_run_results("build", target, None, run_log=log)
    in_airflow(monkeypatch, "dbt_build", attempt="2")
    dbt_results.collect_run_results("build", target, None, run_log=log)
    per_attempt = {}
    for r in node_rows(db):
        per_attempt[r["attempt"]] = per_attempt.get(r["attempt"], 0) + 1
    assert per_attempt == {1: len(BUILD), 2: len(BUILD)}


def test_run_counts_results_are_stored_under_their_own_step(tmp_path, monkeypatch, capsys, db, log):
    """Input: results of the run counts call inside dbt_build (kind counts): the counts
    model failed, one test passed. Expected: rows keyed to step dbt_build_counts (not
    dbt_build, so the main build's result is unchanged), same run and attempt; the JSON
    line is dbt_counts_results."""
    in_airflow(monkeypatch, "dbt_build")
    target = write_target(tmp_path, [
        node("model.p.pipeline_run_row_count", "error", message="relation does not exist"),
        node("test.p.pipeline_run_row_count_key_is_unique", "pass", 1, 0)])
    dbt_results.collect_run_results("counts", target, started("2026-12-02T14:59:00Z"), run_log=log)
    got = node_rows(db)
    assert {(r["run_id"], r["step"], r["attempt"]) for r in got} == {("r1", "dbt_build_counts", 1)}
    assert {r["name"]: r["status"] for r in got} == {
        "pipeline_run_row_count": "error", "pipeline_run_row_count_key_is_unique": "pass"}
    (line,) = json_lines(capsys)
    assert line["event"] == "dbt_counts_results"


def test_stale_results_write_no_node_rows(tmp_path, monkeypatch, capsys, db, log):
    """Input: results generated before --started-at (dbt stopped before writing).
    Expected: nothing collected, no rows, one warning line."""
    in_airflow(monkeypatch, "dbt_build")
    assert dbt_results.collect_run_results("build", write_target(tmp_path),
                                           started("2026-12-02T15:01:00Z"), run_log=log) is None
    assert node_rows(db) == []
    (line,) = json_lines(capsys)
    assert (line["event"], line["level"]) == ("dbt_results_stale", "WARNING")


def test_manual_dbt_run_writes_no_node_rows(tmp_path, monkeypatch, capsys):
    """Input: no PIPELINE_RUN_ID. Expected: JSON counts line only, no connection."""
    for name in ("PIPELINE_RUN_ID", "PIPELINE_ATTEMPT", "PIPELINE_STEP"):
        monkeypatch.delenv(name, raising=False)
    never = run_log.RunLog(connect=lambda: pytest.fail("must not connect"))
    assert dbt_results.collect_run_results("build", write_target(tmp_path), None, run_log=never)
    assert [l["event"] for l in json_lines(capsys)] == ["dbt_build_results"]


def test_collector_always_exits_0(tmp_path, monkeypatch, capsys):
    """Input: a broken run_results.json, and event hours that cannot connect.
    Expected: exit code 0 and one JSON error line for each."""
    in_airflow(monkeypatch, "dbt_build")
    monkeypatch.setattr(event_hours, "pg_connect",
                        lambda: (_ for _ in ()).throw(OSError("connection refused")))
    monkeypatch.setattr(dbt_results, "record_event_hours",
                        lambda: event_hours.record_event_hours(connect=event_hours.pg_connect))
    (tmp_path / "run_results.json").write_text("{not json")
    assert dbt_results.main(["--kind", "build", "--target-path", str(tmp_path)]) == 0
    lines = json_lines(capsys)
    assert [(l["event"], l["level"]) for l in lines] == [
        ("dbt_results_failed", "ERROR"), ("event_hours_failed", "ERROR")]


def test_freshness_lines(tmp_path, capsys):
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


# ---- event hours -----------------------------------------------------------------------

class FakeSilver:
    """Connection whose Silver tables and newest hours are given; a None hour = missing table."""

    def __init__(self, hours):
        self.hours, self.closed, self._result = hours, False, None

    def cursor(self):
        return self

    def execute(self, sql, params=()):
        if sql.startswith("SELECT to_regclass"):
            table = params[0]
            self._result = table if table in self.hours else None
        else:
            table = next(t for t in self.hours if f"FROM {t}" in sql)
            self._result = self.hours[table]

    def fetchone(self):
        return (self._result,)

    def close(self):
        self.closed = True


HOUR_09 = datetime(2026, 12, 2, 9, tzinfo=timezone.utc)
HOUR_13 = datetime(2026, 12, 2, 13, tzinfo=timezone.utc)


def test_event_hours_written_per_source_per_run(monkeypatch, capsys, db, log):
    """Input: Silver tables with known newest hours; measured twice in the same run (retry).
    Expected: three rows (no weather_forecast), the latest attempt's values, connection closed."""
    in_airflow(monkeypatch, "dbt_build")
    silver = {"silver.fire_ems_call": HOUR_09, "silver.police_call": HOUR_09, "silver.weather_history_hour": HOUR_09}
    event_hours.record_event_hours(run_log=log, connect=lambda: FakeSilver(silver))
    in_airflow(monkeypatch, "dbt_build", attempt="2")
    second = FakeSilver(dict(silver, **{"silver.police_call": HOUR_13}))
    hours = event_hours.record_event_hours(run_log=log, connect=lambda: second)
    assert hours == {"fire_ems": HOUR_09, "police": HOUR_13, "weather_history": HOUR_09}
    got = {r["source"]: r for r in rows(db, "ops.source_event_hour", "source")}
    assert set(got) == {"fire_ems", "police", "weather_history"}
    assert got["police"]["latest_event_hour_utc"] == HOUR_13.isoformat()
    assert {(r["run_id"], r["step"], r["attempt"]) for r in got.values()} == {("r1", "dbt_build", 2)}
    assert second.closed
    assert json_lines(capsys)[-1]["event"] == "event_hours"


def test_event_hours_skip_a_missing_silver_table(monkeypatch, capsys, db, log):
    """Input: silver.police_call does not exist. Expected: no police row, one warning line."""
    in_airflow(monkeypatch, "dbt_build")
    silver = {"silver.fire_ems_call": HOUR_09, "silver.weather_history_hour": HOUR_09}
    assert set(event_hours.record_event_hours(run_log=log, connect=lambda: FakeSilver(silver))) == {
        "fire_ems", "weather_history"}
    warnings = [l for l in json_lines(capsys) if l["level"] == "WARNING"]
    assert [(l["event"], l["source"]) for l in warnings] == [("event_hour_table_missing", "police")]


def test_event_hours_outside_airflow_measure_nothing(monkeypatch):
    """Input: no PIPELINE_RUN_ID. Expected: no connection, nothing written."""
    for name in ("PIPELINE_RUN_ID", "PIPELINE_ATTEMPT", "PIPELINE_STEP"):
        monkeypatch.delenv(name, raising=False)
    assert event_hours.record_event_hours(connect=lambda: pytest.fail("must not connect")) is None


# ---- dbt configuration -----------------------------------------------------------------

def test_source_freshness_thresholds_are_the_approved_ones():
    """Expected: warn_after 2 days (fire_ems, police), 26 hours (weather), no error_after,
    loaded_at_field loaded_at; var freshness_warn_after_hours gives the same hours."""
    src = yaml.safe_load((REPO / "dbt/models/bronze/sources.yml").read_text())["sources"][0]
    tables = {t["name"]: t.get("config", {}) for t in src["tables"]}
    approved = {"fire_ems_raw": (2, "day"), "police_raw": (2, "day"),
                "weather_history_raw": (26, "hour"), "weather_forecast_raw": (26, "hour")}
    for table, (count, period) in approved.items():
        cfg = tables[table]
        assert cfg["loaded_at_field"] == "loaded_at", table
        assert cfg["freshness"] == {"warn_after": {"count": count, "period": period}}, table
    assert "freshness" not in tables["loaded_files"]
    hours = yaml.safe_load((REPO / "dbt/dbt_project.yml").read_text())["vars"]["freshness_warn_after_hours"]
    assert hours == {t.removesuffix("_raw"): count * (24 if period == "day" else 1)
                     for t, (count, period) in approved.items()}


def test_ops_tables_are_sources_and_health_view_is_a_view():
    """Expected: models/ops materialized as view in schema ops; the three ops tables are
    sources with not_null keys, never models."""
    ops = yaml.safe_load((REPO / "dbt/dbt_project.yml").read_text())["models"]["emergency_dispatch"]["ops"]
    assert ops == {"+schema": "ops", "+materialized": "view"}
    src = yaml.safe_load((REPO / "dbt/models/ops/sources.yml").read_text())["sources"][0]
    tables = {t["name"]: {c["name"]: c.get("data_tests", []) for c in t["columns"]} for t in src["tables"]}
    assert set(tables) == {"run_log", "dbt_node_result", "source_event_hour"}
    for table in tables:
        assert not list((REPO / "dbt/models").rglob(f"{table}.sql"))
    keys = {"run_log": run_log.KEY_COLUMNS,
            "dbt_node_result": ("run_id", "step", "attempt", "unique_id"),
            "source_event_hour": ("run_id", "source")}
    for table, columns in keys.items():
        assert all(tables[table][c] == ["not_null"] for c in columns), table


def test_health_view_reads_no_dbt_tables():
    """Expected: pipeline_health reads only ops and bronze sources, never a dbt model (ref),
    so replacing a dbt table cannot drop the view with it."""
    sql = (REPO / "dbt/models/ops/pipeline_health.sql").read_text()
    assert "ref(" not in sql
    assert set(re.findall(r"source\('(\w+)', '(\w+)'\)", sql)) == {
        ("ops", "run_log"), ("ops", "dbt_node_result"), ("ops", "source_event_hour"),
        ("bronze", "loaded_files")}
