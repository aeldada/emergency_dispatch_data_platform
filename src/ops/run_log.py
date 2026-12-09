"""Pipeline run log and the two dbt-run tables in schema ops of dispatch_pg.

Tables (created here with CREATE IF NOT EXISTS; dbt only reads them as sources):
  ops.run_log            one row per run_id × step × source × attempt
  ops.dbt_node_result    one row per run_id × step × attempt × dbt node (model, seed, test)
  ops.source_event_hour  one row per run_id × source: the newest event hour in Silver

ops.run_log
  step = Airflow task_id; source = the data source, or 'all' for the task's own row.
  Two kinds of writer, never competing:
    Airflow callbacks   status, start, end, duration and error of the task row ('all' or
                        the ingest task's source); at the end of a task they also set the
                        status of that attempt's per-source rows (close_source_rows_sql)
    pipeline steps      metrics (rows, watermarks, api_calls, source_run_id) and, on
                        per-source rows only, the source's own start, end and duration
                        and the ingest's schema warnings (schema_warnings);
                        never status (a status key is refused with ValueError)
  Every write is an upsert on the key, so the order of writers does not matter.

A failed write never fails the task: one JSON error line "run_log write failed" with the
reason, then the caller continues. No retry loop. Rows are never deleted.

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
# A step may write these only on a per-source row: the task row's times belong to the callbacks.
SOURCE_TIME_COLUMNS = ("started_at_utc", "ended_at_utc", "duration_s")
# Ingest steps only, per-source row: columns that differed from the expected list.
SOURCE_NOTE_COLUMNS = ("schema_warnings",)
SOURCE_FINISHED_STATUS = "success"
ERROR_MAX_CHARS = 500
CONNECT_TIMEOUT_S = 5

# Table definitions shared by Postgres and the unit tests (portable column types).
RUN_LOG_DDL = """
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
    schema_warnings   text,
    error             text,
    PRIMARY KEY (run_id, step, source, attempt)
)
"""
DBT_NODE_RESULT_DDL = """
CREATE TABLE IF NOT EXISTS ops.dbt_node_result (
    run_id             text             NOT NULL,
    step               text             NOT NULL,
    attempt            integer          NOT NULL,
    unique_id          text             NOT NULL,
    resource_type      text             NOT NULL,
    name               text             NOT NULL,
    status             text             NOT NULL,
    failures           bigint,
    rows_affected      bigint,
    execution_time_s   double precision,
    message            text,
    dbt_invocation_id  text,
    generated_at_utc   timestamptz,
    recorded_at_utc    timestamptz      NOT NULL,
    PRIMARY KEY (run_id, step, attempt, unique_id)
)
"""
SOURCE_EVENT_HOUR_DDL = """
CREATE TABLE IF NOT EXISTS ops.source_event_hour (
    run_id                 text         NOT NULL,
    source                 text         NOT NULL,
    latest_event_hour_utc  timestamptz,
    measured_at_utc        timestamptz  NOT NULL,
    step                   text         NOT NULL,
    attempt                integer      NOT NULL,
    PRIMARY KEY (run_id, source)
)
"""
TABLE_DDLS = (RUN_LOG_DDL, DBT_NODE_RESULT_DDL, SOURCE_EVENT_HOUR_DDL)
# Columns added after the table first existed: CREATE IF NOT EXISTS leaves an existing
# table as it is, so each is added here (Postgres; no-op when the column is there).
ADD_COLUMN_DDLS = (
    "ALTER TABLE ops.run_log ADD COLUMN IF NOT EXISTS schema_warnings text",
)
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


def ensure_tables(conn):
    """Create schema ops and its three tables if missing, add newer columns to existing
    tables (idempotent), then commit."""
    cur = conn.cursor()
    cur.execute(DDL_LOCK)
    cur.execute(SCHEMA_DDL)
    for ddl in TABLE_DDLS + ADD_COLUMN_DDLS:
        cur.execute(ddl)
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

def _upsert(table, key_columns, row, update_columns):
    """INSERT … ON CONFLICT (key) DO UPDATE SET each update column from the new row."""
    columns = list(row)
    placeholders = ", ".join(["%s"] * len(columns))
    sql = (f"INSERT INTO {table} ({', '.join(columns)}) VALUES ({placeholders}) "
           f"ON CONFLICT ({', '.join(key_columns)}) DO UPDATE SET "
           + ", ".join(f"{c} = EXCLUDED.{c}" for c in update_columns))
    return sql, list(row.values())


def _run_log_upsert(key, values, update_sql):
    columns = list(KEY_COLUMNS) + list(values)
    placeholders = ", ".join(["%s"] * len(columns))
    sql = (f"INSERT INTO ops.run_log ({', '.join(columns)}) VALUES ({placeholders}) "
           f"ON CONFLICT (run_id, step, source, attempt) DO UPDATE SET {update_sql}")
    params = [key["run_id"], key["step"], key["source"], key["attempt"]] + list(values.values())
    return sql, params


def start_sql(key, started_at):
    """Callback, attempt start: status running + start time."""
    return _run_log_upsert(key, {"status": "running", "started_at_utc": started_at},
                           "status = EXCLUDED.status, started_at_utc = EXCLUDED.started_at_utc")


def end_sql(key, status, started_at, ended_at, error=None):
    """Callback, attempt end (success / up_for_retry / failed). Keeps an existing start."""
    duration = (ended_at - started_at).total_seconds() if started_at and ended_at else None
    return _run_log_upsert(
        key,
        {"status": status, "started_at_utc": started_at, "ended_at_utc": ended_at,
         "duration_s": duration, "error": short_error(error)},
        "status = EXCLUDED.status, "
        "started_at_utc = COALESCE(run_log.started_at_utc, EXCLUDED.started_at_utc), "
        "ended_at_utc = EXCLUDED.ended_at_utc, duration_s = EXCLUDED.duration_s, "
        "error = EXCLUDED.error",
    )


def close_source_rows_sql(key, status, error=None):
    """Callback, end of a task: status of the per-source rows of the same run, step and attempt.

    A source with an end time finished its work and committed it: 'success'. A source
    without an end time was cut off by the task's end: the task's status and error.
    Only for the task row (source 'all'); a task without per-source rows updates nothing.
    """
    if key["source"] != ALL:
        return None
    sql = (
        "UPDATE ops.run_log SET "
        "status = CASE WHEN ended_at_utc IS NOT NULL THEN %s ELSE %s END, "
        "error = CASE WHEN ended_at_utc IS NOT NULL THEN NULL ELSE %s END "
        "WHERE run_id = %s AND step = %s AND attempt = %s AND source <> %s"
    )
    params = [SOURCE_FINISHED_STATUS, status, short_error(error),
              key["run_id"], key["step"], key["attempt"], ALL]
    return sql, params


def metrics_sql(key, metrics):
    """Pipeline step: metric columns, plus the time and note columns on a per-source row.
    Refuses any other column (no status writes) and time or note columns on the task row."""
    allowed = set(METRIC_COLUMNS)
    if key["source"] != ALL:
        allowed |= set(SOURCE_TIME_COLUMNS) | set(SOURCE_NOTE_COLUMNS)
    unknown = set(metrics) - allowed
    if unknown:
        raise ValueError(f"not a metric column for source {key['source']!r}: {sorted(unknown)}")
    values = {c: v for c, v in metrics.items() if v is not None}
    if not values:
        return None
    return _run_log_upsert(key, values, ", ".join(f"{c} = EXCLUDED.{c}" for c in values))


def dbt_node_result_sql(key, node):
    """One dbt node result row; a rerun of the same attempt replaces it."""
    row = {"run_id": key["run_id"], "step": key["step"], "attempt": key["attempt"], **node}
    keys = ("run_id", "step", "attempt", "unique_id")
    return _upsert("ops.dbt_node_result", keys, row, [c for c in row if c not in keys])


def source_event_hour_sql(key, source, latest_event_hour, measured_at):
    """The newest event hour of one source in this run; the latest attempt replaces it."""
    row = {"run_id": key["run_id"], "source": source,
           "latest_event_hour_utc": latest_event_hour, "measured_at_utc": measured_at,
           "step": key["step"], "attempt": key["attempt"]}
    return _upsert("ops.source_event_hour", ("run_id", "source"), row,
                   ["latest_event_hour_utc", "measured_at_utc", "step", "attempt"])


# ---- Writer -----------------------------------------------------------------------

class RunLog:
    """Executes writes to the ops tables; every failure is logged once and swallowed."""

    def __init__(self, connect=pg_connect, ensure=ensure_tables):
        self._connect = connect
        self._ensure = ensure

    def _write(self, statements, key):
        """Run the statements in one transaction. None entries are left out."""
        statements = [s for s in statements if s is not None]
        if not statements:
            return True
        conn = None
        try:
            conn = self._connect()
            if self._ensure is not None:
                self._ensure(conn)
            cur = conn.cursor()
            for sql, params in statements:
                cur.execute(sql, params)
            conn.commit()
            return True
        except Exception as error:                      # a log write never fails the task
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
        return self._write([start_sql(key, started_at or utc_now())], key)

    def end_attempt(self, key, status, started_at=None, ended_at=None, error=None):
        return self._write([end_sql(key, status, started_at, ended_at or utc_now(), error),
                            close_source_rows_sql(key, status, error)], key)

    def record_metrics(self, key, **metrics):
        return self._write([metrics_sql(key, metrics)], key)

    def record_dbt_node_results(self, key, nodes):
        return self._write([dbt_node_result_sql(key, node) for node in nodes], key)

    def record_event_hours(self, key, hours, measured_at=None):
        measured_at = measured_at or utc_now()
        return self._write([source_event_hour_sql(key, source, hour, measured_at)
                            for source, hour in hours.items()], key)


def airflow_key(source=ALL, ctx=None):
    """Run-log key of this Airflow attempt for `source`, or None outside Airflow."""
    ctx = ctx if ctx is not None else step_context()
    if not ctx.in_airflow:
        return None
    return {"run_id": ctx.run_id, "step": ctx.step, "source": source, "attempt": ctx.attempt}


def record_step_metrics(source, run_log=None, ctx=None, **metrics):
    """For pipeline steps: write metrics to this Airflow attempt's row for `source`.

    Outside Airflow (no PIPELINE_RUN_ID) nothing is written.
    Returns True when written, False when skipped or failed.
    """
    key = airflow_key(source, ctx)
    if key is None:
        return False
    return (run_log or RunLog()).record_metrics(key, **metrics)
