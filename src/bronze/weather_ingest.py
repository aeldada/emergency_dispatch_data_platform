"""Ingestion: Open-Meteo weather → S3 Bronze, two sources.

weather_history (archive API), mode decided ONLY by the watermark:
  watermark None   → backfill, ONE request per year (backfill_start_year → current
                     year), resumable through backfill_progress_weather_history.json
                     in the same state store as the SODA backfill progress files;
                     the watermark is written only after ALL years are saved.
  watermark exists → one request from (watermark − overlap_days) to today (UTC).
  Hours later than the fetch time are dropped. The watermark is the last saved
  UTC hour and moves only after the file AND the manifest are in S3.

weather_forecast (forecast API): every run fetches the next forecast_days days and
  keeps every download. No watermark.

Schema check (src/bronze/schema_check.py): before conversion, the answer's hourly arrays
must hold 'time' and every hourly variable (else stop, nothing written); an extra array
is a warning.

Every download is converted from Open-Meteo's column arrays to a JSON list of rows,
one per hour: hour_utc, the hourly variables, fetched_at_utc, the returned grid point
(grid_latitude, grid_longitude, grid_elevation) and run_id.

S3 layout (every download in its own run folder, nothing overwritten):
  raw/weather_history/backfill/run_<run_id>/year=YYYY.json
  raw/weather_history/load_date=<UTC date>/run_<run_id>/page_0001.json
  raw/weather_forecast/load_date=<UTC date>/run_<run_id>/page_0001.json
  manifests/<source>/run_<run_id>.jsonl   (rows, bytes, SHA-256, api_calls per file)

Run from the repo root:
  python -m src.bronze.weather_ingest --source weather_history
  python -m src.bronze.weather_ingest --source weather_forecast
"""

import argparse
import time
from datetime import date, datetime, timedelta, timezone

import requests

from src.bronze.progress import S3BackfillProgress
from src.bronze.schema_check import SchemaCheck, with_schema_warnings
from src.bronze.writer import S3BronzeWriter
from src.config import load_config
from src.ops.jsonlog import log_event
from src.ops.run_log import record_step_metrics, short_error
from src.watermark import S3WatermarkStore

HISTORY = "weather_history"
FORECAST = "weather_forecast"
SOURCES = (HISTORY, FORECAST)

HOUR_FORMAT = "%Y-%m-%dT%H:%M:%SZ"     # hour_utc, fetched_at_utc and the watermark


class OpenMeteoClient:
    """GET requests to Open-Meteo; counts every HTTP request it sends (api_calls)."""

    def __init__(self, timeout_s=120, retries=5, sleep=time.sleep):
        self._session = requests.Session()
        self.timeout_s = timeout_s
        self.retries = retries
        self._sleep = sleep
        self.calls = 0                      # every request sent, retries included

    def get(self, url, params):
        """Return the JSON body. Retries network errors, HTTP 429 and 5xx (2 s, 4 s, …
        max 120 s); any other 4xx is raised at once (a bug on our side)."""
        for attempt in range(self.retries + 1):
            try:
                self.calls += 1
                response = self._session.get(url, params=params, timeout=self.timeout_s)
                if response.status_code == 429 or response.status_code >= 500:
                    raise requests.ConnectionError(f"HTTP {response.status_code} from {url}")
                response.raise_for_status()
                return response.json()
            except requests.HTTPError:
                raise
            except requests.RequestException:
                if attempt == self.retries:
                    raise
            self._sleep(min(2 ** attempt * 2, 120))


def utc_text(moment):
    """datetime → 'YYYY-MM-DDTHH:MM:SSZ' (UTC)."""
    return moment.astimezone(timezone.utc).strftime(HOUR_FORMAT)


def to_rows(payload, variables, fetched_at, run_id):
    """Open-Meteo column arrays → list of rows, one per hour.

    The request uses timezone=GMT, so 'time' values are UTC without a marker.
    """
    hourly = payload["hourly"]
    if payload.get("utc_offset_seconds", 0) != 0:
        raise ValueError("Open-Meteo answered with a non-UTC time zone")
    fetched = utc_text(fetched_at)
    rows = []
    for i, stamp in enumerate(hourly["time"]):
        row = {"hour_utc": stamp + ":00Z"}           # '2025-01-01T00:00' → '…T00:00:00Z'
        for var in variables:
            row[var] = hourly[var][i]
        row.update({
            "fetched_at_utc": fetched,
            "grid_latitude": payload["latitude"],
            "grid_longitude": payload["longitude"],
            "grid_elevation": payload["elevation"],
            "run_id": run_id,
        })
        rows.append(row)
    return rows


def drop_future_hours(rows, fetched_at):
    """Keep only hours that started at or before the fetch time."""
    limit = utc_text(fetched_at)
    return [r for r in rows if r["hour_utc"] <= limit]


def newest_hour(rows):
    return max((r["hour_utc"] for r in rows), default=None)


def history_window_start(watermark, overlap_days):
    """First UTC date to request: date of (watermark − overlap_days)."""
    moment = datetime.strptime(watermark, HOUR_FORMAT).replace(tzinfo=timezone.utc)
    return (moment - timedelta(days=overlap_days)).date()


def base_params(wcfg):
    return {
        "latitude": wcfg["latitude"],
        "longitude": wcfg["longitude"],
        "timezone": wcfg["timezone"],
        "hourly": ",".join(wcfg["hourly_variables"]),
    }


def check_payload(schema, payload, window):
    """Schema check of one API answer: its hourly array names are the columns."""
    schema.check_columns((payload.get("hourly") or {}).keys(), window)
    schema.finish_batch(window)


def fetch_history(client, wcfg, start, end, run_id, now, schema):
    """One archive request start..end (dates, inclusive), schema-checked; future hours dropped.

    Returns (kept rows, number of hours dropped as future).
    """
    params = dict(base_params(wcfg), start_date=start.isoformat(), end_date=end.isoformat())
    payload = client.get(wcfg["history_url"], params)
    check_payload(schema, payload, f"{start}..{end}")
    rows = to_rows(payload, wcfg["hourly_variables"], now, run_id)
    kept = drop_future_hours(rows, now)
    return kept, len(rows) - len(kept)


def year_is_complete(entry, year, current_year):
    """A saved year counts only if it reached 31 Dec, or is still the current year."""
    return entry is not None and (entry["end_date"] == f"{year}-12-31" or year == current_year)


def run_history_backfill(wcfg, client, writer, progress, wm_store, run_id, now, schema):
    """One request per year; resumes at the next year not yet saved."""
    current_year = now.year
    prog = progress.read(HISTORY) or {
        "source": HISTORY,
        "backfill_start_year": wcfg["backfill_start_year"],
        "years_saved": {},
        "status": "running",
    }
    prog["run_id"] = run_id
    manifest = f"run_{run_id}.jsonl"
    calls_before_run = client.calls
    rows_in = rows_out = 0                  # hours returned / saved by this run

    for year in range(wcfg["backfill_start_year"], current_year + 1):
        if year_is_complete(prog["years_saved"].get(str(year)), year, current_year):
            continue
        start = date(year, 1, 1)
        end = date(year, 12, 31) if year < current_year else now.date()
        calls_before = client.calls
        rows, dropped = fetch_history(client, wcfg, start, end, run_id, now, schema)
        calls = client.calls - calls_before
        key = writer.write_file(rows, f"backfill/run_{run_id}", f"year={year}.json",
                                f"{start}..{end}", api_calls=calls)
        writer.flush_manifest(manifest, clear=False)
        # A year counts as saved only after its file AND the run manifest are in S3.
        rows_in += len(rows) + dropped
        rows_out += len(rows)
        prog["years_saved"][str(year)] = {"file": key, "rows": len(rows),
                                          "end_date": end.isoformat(),
                                          "newest_hour_utc": newest_hour(rows)}
        progress.write(HISTORY, prog)
        print(f"{HISTORY}: year {year} | {key} | rows {len(rows)} | "
              f"future hours dropped {dropped} | api_calls {calls}")

    newest = max(e["newest_hour_utc"] for e in prog["years_saved"].values()
                 if e["newest_hour_utc"])
    wm_store.write(HISTORY, newest)          # only now: every year is saved
    prog["status"] = "complete"
    progress.write(HISTORY, prog)
    print(f"{HISTORY}: BACKFILL COMPLETE | watermark -> {newest} | "
          f"api_calls this run {client.calls - calls_before_run}")
    return with_schema_warnings({"rows_in": rows_in, "rows_out": rows_out,
                                 "watermark_before": None, "watermark_after": newest,
                                 "source_run_id": run_id}, schema)


def run_history_incremental(wcfg, client, writer, wm_store, run_id, load_date, old, now,
                            schema):
    """From (watermark − overlap_days) to today; watermark moves after file + manifest."""
    start = history_window_start(old, wcfg["overlap_days"])
    calls_before = client.calls
    rows, dropped = fetch_history(client, wcfg, start, now.date(), run_id, now, schema)
    calls = client.calls - calls_before
    writer.write_page(rows, f"load_date={load_date}/run_{run_id}", 1,
                      f"{start}..{now.date()}", api_calls=calls)
    key, n = writer.flush_manifest(f"run_{run_id}.jsonl")      # manifest first …
    new = max(old, newest_hour(rows) or old)
    wm_store.write(HISTORY, new)                               # … then the watermark
    print(f"{HISTORY}: INCREMENTAL {start}..{now.date()} | rows {n} | "
          f"future hours dropped {dropped} | "
          f"watermark {old} -> {new} | api_calls {calls} | {key}")
    return with_schema_warnings({"rows_in": n + dropped, "rows_out": n,
                                 "watermark_before": old, "watermark_after": new,
                                 "source_run_id": run_id}, schema)


def run_forecast(wcfg, client, writer, run_id, load_date, now, schema):
    """Next forecast_days days, schema-checked; every download kept; no watermark."""
    params = dict(base_params(wcfg), forecast_days=wcfg["forecast_days"])
    calls_before = client.calls
    payload = client.get(wcfg["forecast_url"], params)
    calls = client.calls - calls_before
    check_payload(schema, payload, f"forecast_days={wcfg['forecast_days']}")
    rows = to_rows(payload, wcfg["hourly_variables"], now, run_id)
    writer.write_page(rows, f"load_date={load_date}/run_{run_id}", 1,
                      f"forecast_days={wcfg['forecast_days']}", api_calls=calls)
    key, n = writer.flush_manifest(f"run_{run_id}.jsonl")
    print(f"{FORECAST}: rows {n} | api_calls {calls} | grid "
          f"({payload['latitude']}, {payload['longitude']}, {payload['elevation']} m) | {key}")
    return with_schema_warnings({"rows_in": n, "rows_out": n, "source_run_id": run_id}, schema)


def main():
    parser = argparse.ArgumentParser(description="Open-Meteo → S3 Bronze ingestion")
    parser.add_argument("--source", choices=SOURCES, required=True)
    args = parser.parse_args()

    config = load_config()
    wcfg = config["weather"]
    bucket = config["aws"]["bucket"]
    now = datetime.now(timezone.utc)
    run_id, load_date = now.strftime("%Y%m%dT%H%MZ"), now.strftime("%Y-%m-%d")
    client = OpenMeteoClient()
    writer = S3BronzeWriter(bucket, args.source, run_id, load_date)
    schema = SchemaCheck.from_config(config, args.source)
    started = time.monotonic()
    log_event("ingest_start", f"{args.source}: ingest started", source=args.source,
              source_run_id=run_id)

    try:
        if args.source == FORECAST:
            metrics = run_forecast(wcfg, client, writer, run_id, load_date, now, schema)
        else:
            wm_store = S3WatermarkStore(bucket, config["state"]["s3_prefix"])
            old = wm_store.read(HISTORY)
            if old is None:
                progress = S3BackfillProgress(bucket, config["state"]["s3_prefix"])
                metrics = run_history_backfill(wcfg, client, writer, progress, wm_store,
                                               run_id, now, schema)
            else:
                metrics = run_history_incremental(wcfg, client, writer, wm_store, run_id,
                                                  load_date, old, now, schema)
    except Exception as error:
        log_event("ingest_failed", f"{args.source}: ingest failed", level="ERROR",
                  source=args.source, source_run_id=run_id, api_calls=client.calls,
                  reason=short_error(error))
        raise
    metrics["api_calls"] = client.calls
    record_step_metrics(args.source, **metrics)
    log_event("ingest_summary", f"{args.source}: ingest done", source=args.source,
              duration_s=round(time.monotonic() - started, 1), **metrics)

    print(f"{args.source}: run {run_id} | api_calls {client.calls} | "
          f"duration {time.monotonic() - started:.1f}s")


if __name__ == "__main__":
    main()
