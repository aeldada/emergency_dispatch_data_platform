"""Pipeline run log: plain Postgres table dispatch_pg.ops.run_log (Stage 11, H1–H3, X1, X4).

H1  Created here (idempotent CREATE IF NOT EXISTS, like the loader's ensure_schema);
    declared in dbt as a source, never a dbt model.
H2  One row per run_id × step × source × attempt (primary key on all four).
    step = Airflow task_id; source = the data source, or 'all' for a task that is not
    about one source (gate, loader task row, dbt tasks) — never NULL (owner decision 3).
H3  Two kinds of writer, never competing for status:
      Airflow callbacks   start_attempt / end_attempt: status, start, end, duration, error
      pipeline steps      record_metrics: rows, watermarks, api_calls, source_run_id —
                          never status (a status key is refused with ValueError)
    Every write is an upsert on the key, so the order of writers does not matter.
X1  A failed write never fails the task: one JSON error line "run_log write failed"
    with the reason, then the caller continues. No retry loop.
X4  Rows are never deleted.

Driver: psycopg 3 if importable (project virtualenv), otherwise psycopg2 (Airflow's own
Python, where the callbacks run). Both use %s parameters. Imported lazily, so this module
imports only the standard library.
"""

import os
from datetime import datetime, timezone

from src.ops.context import step_context
from src.ops.jsonlog import log_event

ALL = "all"
KEY_COLUMNS = ("run_id", "step", "source", "attempt")
METRIC_COLUMNS = ("rows_in", "rows_out", "rows_rejected", "watermark_before",
                  "watermark_after", "api_calls", "source_run_id")
ERROR_MAX_CHARS = 500
CONNECT_TIMEOUT_S = 5

# Table definition shared by Postgres and the unit tests (portable column types).
TABLE_DDL = """
CREATE TABLE IF NOT EXISTS ops.run_log (
    run_id            text             NOT NULL,
    step              text             NOT NULL,
    source            text             NOT NULL,
    attempt           integer          NOT NULL,
    status            text,
    started_at_utc    timestamptz,
    ended_at_utc      timestamptz,
    duration_s        double precision,
    rows_in           bigint,
    rows_out          bigint,
    rows_rejected     bigint,
    watermark_before  text,
    watermark_after   text,
    api_calls         integer,
    source_run_id     text,
    error             text,
    PRIMARY KEY (run_id, step, source, attempt)
)
"""
# Parallel tasks may create the schema at the same moment on the first run:
# a transaction-level advisory lock serialises the DDL.
DDL_LOCK = "SELECT pg_advisory_xact_lock(hashtext('ops.run_log ddl'))"
SCHEMA_DDL = "CREATE SCHEMA IF NOT EXISTS ops"


def pg_connect():
    """Connect to dispatch_pg with PG_* from the environment (password never logged)."""
    params = dict(
        host=os.environ["PG_HOST"],
        port=os.environ["PG_PORT"],
        user=os.environ["PG_USER"],
        password=os.environ["PG_PASSWORD"],
        dbname=os.environ["PG_DATABASE"],
        connect_timeout=CONNECT_TIMEOUT_S,
    )
    try:
        import psycopg
        return psycopg.connect(**params)
    except ImportError:
        import psycopg2
        return psycopg2.connect(**params)


def ensure_table(conn):
    """Create schema ops and table ops.run_log if missing (idempotent), then commit."""
    cur = conn.cursor()
    cur.execute(DDL_LOCK)
    cur.execute(SCHEMA_DDL)
    cur.execute(TABLE_DDL)
    conn.commit()


def utc_now():
    return datetime.now(timezone.utc)


def short_error(error):
    """'ExceptionType: message', one line, at most ERROR_MAX_CHARS characters."""
    if error is None:
        return None
    text = f"{type(error).__name__}: {error}" if isinstance(error, BaseException) else str(error)
    text = " ".join(text.split())
    return text[:ERROR_MAX_CHARS]


# ---- SQL builders (pure functions: tested without a database) ------------------------

def _upsert(key, values, update_sql):
    columns = list(KEY_COLUMNS) + list(values)
    placeholders = ", ".join(["%s"] * len(columns))
    sql = (f"INSERT INTO ops.run_log ({', '.join(columns)}) VALUES ({placeholders}) "
           f"ON CONFLICT (run_id, step, source, attempt) DO UPDATE SET {update_sql}")
    params = [key["run_id"], key["step"], key["source"], key["attempt"]] + list(values.values())
    return sql, params


def start_sql(key, started_at):
    """Callback, attempt start: status running + start time."""
    return _upsert(key, {"status": "running", "started_at_utc": started_at},
                   "status = EXCLUDED.status, started_at_utc = EXCLUDED.started_at_utc")


def end_sql(key, status, started_at, ended_at, error=None):
    """Callback, attempt end (success / up_for_retry / failed). Keeps an existing start."""
    duration = (ended_at - started_at).total_seconds() if started_at and ended_at else None
    return _upsert(
        key,
        {"status": status, "started_at_utc": started_at, "ended_at_utc": ended_at,
         "duration_s": duration, "error": short_error(error)},
        "status = EXCLUDED.status, "
        "started_at_utc = COALESCE(run_log.started_at_utc, EXCLUDED.started_at_utc), "
        "ended_at_utc = EXCLUDED.ended_at_utc, duration_s = EXCLUDED.duration_s, "
        "error = EXCLUDED.error",
    )


def metrics_sql(key, metrics):
    """Pipeline step: metric columns only. Refuses any other column (no status writes)."""
    unknown = set(metrics) - set(METRIC_COLUMNS)
    if unknown:
        raise ValueError(f"not a metric column: {sorted(unknown)}")
    values = {c: v for c, v in metrics.items() if v is not None}
    if not values:
        return None
    return _upsert(key, values, ", ".join(f"{c} = EXCLUDED.{c}" for c in values))


# ---- Writer -----------------------------------------------------------------------

class RunLog:
    """Executes run-log writes; every failure is logged once and swallowed (X1)."""

    def __init__(self, connect=pg_connect, ensure=ensure_table):
        self._connect = connect
        self._ensure = ensure

    def _write(self, built, key):
        if built is None:
            return True
        sql, params = built
        conn = None
        try:
            conn = self._connect()
            if self._ensure is not None:
                self._ensure(conn)
            conn.cursor().execute(sql, params)
            conn.commit()
            return True
        except Exception as error:                      # X1: never fail the task
            log_event("run_log_write_failed", "run_log write failed", level="ERROR",
                      source=key.get("source"), reason=short_error(error),
                      key={k: key.get(k) for k in KEY_COLUMNS})
            return False
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass

    def start_attempt(self, key, started_at=None):
        return self._write(start_sql(key, started_at or utc_now()), key)

    def end_attempt(self, key, status, started_at=None, ended_at=None, error=None):
        return self._write(end_sql(key, status, started_at, ended_at or utc_now(), error), key)

    def record_metrics(self, key, **metrics):
        return self._write(metrics_sql(key, metrics), key)


def record_step_metrics(source, run_log=None, ctx=None, **metrics):
    """For pipeline steps: write metrics to this Airflow attempt's row for `source`.

    Outside Airflow (no PIPELINE_RUN_ID) nothing is written (owner decision 8).
    Returns True when written, False when skipped or failed.
    """
    ctx = ctx if ctx is not None else step_context()
    if not ctx.in_airflow:
        return False
    key = {"run_id": ctx.run_id, "step": ctx.step, "source": source, "attempt": ctx.attempt}
    return (run_log or RunLog()).record_metrics(key, **metrics)
