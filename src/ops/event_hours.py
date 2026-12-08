"""Newest event hour per data source, measured in the Silver tables after a dbt build.

Written to ops.source_event_hour, one row per run and source, so the health view never
reads a table that dbt replaces. Each Silver table is measured as it stands at that
moment. A Silver table that does not exist is left out (one JSON warning line).

  fire_ems         newest received hour in silver.fire_ems_call
  police           newest received hour in silver.police_call
  weather_history  newest hour in silver.weather_history_hour
weather_forecast is not measured: its hours lie in the future.
"""

from src.ops.jsonlog import log_event
from src.ops.run_log import ALL, RunLog, airflow_key, pg_connect, short_error

# source -> (Silver table, SQL for the newest event hour)
EVENT_HOUR_QUERIES = {
    "fire_ems": ("silver.fire_ems_call",
                 "SELECT date_trunc('hour', max(received_utc)) FROM silver.fire_ems_call"),
    "police": ("silver.police_call",
               "SELECT date_trunc('hour', max(received_utc)) FROM silver.police_call"),
    "weather_history": ("silver.weather_history_hour",
                        "SELECT max(hour_utc) FROM silver.weather_history_hour"),
}


def measure_event_hours(conn):
    """{source: newest event hour} for every Silver table that exists."""
    hours = {}
    cur = conn.cursor()
    for source, (table, query) in EVENT_HOUR_QUERIES.items():
        cur.execute("SELECT to_regclass(%s)", [table])
        if cur.fetchone()[0] is None:
            log_event("event_hour_table_missing", f"{table} not found; no event hour for {source}",
                      level="WARNING", source=source, table=table)
            continue
        cur.execute(query)
        hours[source] = cur.fetchone()[0]
    return hours


def record_event_hours(run_log=None, connect=pg_connect, ctx=None):
    """Measure and store the event hours of this Airflow attempt. Outside Airflow nothing
    is measured. Never raises: returns the hours written, or None."""
    key = airflow_key(ALL, ctx)
    if key is None:
        return None
    conn = None
    try:
        conn = connect()
        hours = measure_event_hours(conn)
    except Exception as error:
        log_event("event_hours_failed", "event hours could not be measured", level="ERROR",
                  source=ALL, reason=short_error(error))
        return None
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass
    (run_log or RunLog()).record_event_hours(key, hours)
    log_event("event_hours", f"newest event hours: {hours}", source=ALL,
              hours={s: h.isoformat() if h is not None else None for s, h in hours.items()})
    return hours
