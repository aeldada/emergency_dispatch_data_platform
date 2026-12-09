"""Ingestion: SODA API → S3 Bronze, per source (D-47).

Mode is decided ONLY by the watermark:
  watermark exists → incremental (since = watermark − overlap)
  watermark None   → backfill month by month + undated rows, resumable;
                     the watermark is written only when ALL of it is done.
Test scope: --months YYYY-MM ... runs those months only; it writes raw files
and month manifests but never touches backfill progress or the watermark.
Schema check (src/bronze/schema_check.py): key columns on every page before it is
written, non-key and added columns over each whole batch before its manifest.

Run from the repo root:
  python -m src.bronze.ingest
  python -m src.bronze.ingest --source police --months 2025-01
"""

import argparse
from datetime import datetime, timezone
from src.bronze.progress import S3BackfillProgress
from src.bronze.schema_check import SchemaCheck, with_schema_warnings
from src.bronze.writer import S3BronzeWriter
from src.config import load_config
from src.ops.jsonlog import log_event
from src.ops.run_log import record_step_metrics, short_error
from src.soda_client import SodaClient
from src.watermark import S3WatermarkStore, window_start


def later(a, b):
    """The later of two data_loaded_at strings (None-safe)."""
    if a is None:
        return b
    if b is None:
        return a
    return max(a, b)


def newest_in(rows):
    """Newest data_loaded_at in a page, or None if no row has one."""
    stamps = [r["data_loaded_at"] for r in rows if r.get("data_loaded_at")]
    return max(stamps) if stamps else None


def next_month(month):
    """'2025-12' -> '2026-01'."""
    y, m = map(int, month.split("-"))
    return f"{y + 1}-01" if m == 12 else f"{y}-{m + 1:02d}"


def months_from(start, end):
    """Inclusive list of months 'YYYY-MM' from start to end."""
    out, m = [], start
    while m <= end:
        out.append(m)
        m = next_month(m)
    return out


def month_where(col, month):
    """SoQL filter for one calendar month on the call-date column."""
    return f"{col} >= '{month}-01T00:00:00' AND {col} < '{next_month(month)}-01T00:00:00'"


def fetch_and_write(client, writer, ds, where, order, prefix, window, schema,
                    key_columns=None):
    """Fetch all pages for one window, check and write each; return (pages, newest).

    Each page's key columns (all, or `key_columns` when given) are checked before it is
    written; the whole window is compared with the non-key list after its last page.
    """
    pages, newest = 0, None
    for rows in client.fetch_where(ds["id"], where, order):
        schema.check_page(rows, window, key_columns)
        pages += 1
        writer.write_page(rows, prefix, pages, window)
        newest = later(newest, newest_in(rows))
    schema.finish_batch(window)
    return pages, newest


def run_incremental(name, ds, client, wm_store, writer, run_id, load_date, old, schema):
    """Daily path: since = watermark − overlap → checked pages → manifest → watermark."""
    since = window_start(old, ds["overlap_days"])
    newest = old
    pages = 0
    for rows in client.fetch_since(ds["id"], since, ds["key"]):
        schema.check_page(rows, since)                         # key columns, before the write
        pages += 1
        writer.write_page(rows, f"load_date={load_date}/run_{run_id}", pages, since)
        newest = later(newest, newest_in(rows))
    schema.finish_batch(since)                                 # non-key and added columns

    key, rows = writer.flush_manifest(f"run_{run_id}.jsonl")   # manifest first …
    wm_store.write(name, newest)                               # … then the watermark
    print(f"{name}: INCREMENTAL since {since} | pages {pages} | rows {rows} | "
          f"watermark {old} -> {newest} | {key}")
    return with_schema_warnings({"rows_in": rows, "rows_out": rows, "watermark_before": old,
                                 "watermark_after": newest, "source_run_id": run_id}, schema)


def run_backfill(name, ds, client, wm_store, progress, writer, run_id, test_months, schema):
    """Bootstrap path (watermark None), or a test run limited to some months."""
    col, order = ds["date_column"], ds["key"]
    current = datetime.now(timezone.utc).strftime("%Y-%m")

    # Test scope: write raw files + month manifests, but no progress, no watermark.
    if test_months:
        for m in test_months:
            pages, _ = fetch_and_write(client, writer, ds, month_where(col, m), order,
                                       f"backfill/month={m}", m, schema)
            key, rows = writer.flush_manifest(f"backfill/month={m}.jsonl")
            print(f"{name}: TEST month {m} | pages {pages} | rows {rows} | {key} "
                  f"| progress/watermark untouched")
        return None                                # test scope: no run-log metrics

    # Full backfill: resume from progress if a previous run stopped part-way.
    prog = progress.read(name) or {
        "source": name,
        "backfill_start": ds["backfill_start"],
        "last_completed_month": None,
        "null_dates_completed": False,
        "newest_loaded_at": None,
        "status": "running",
    }
    prog["run_id"] = run_id
    start = (next_month(prog["last_completed_month"]) if prog["last_completed_month"]
             else ds["backfill_start"])
    total = 0                                      # rows written by this run

    for m in months_from(start, current):
        pages, newest = fetch_and_write(client, writer, ds, month_where(col, m), order,
                                        f"backfill/month={m}", m, schema)
        key, rows = writer.flush_manifest(f"backfill/month={m}.jsonl")
        # A month counts as complete only after its pages AND manifest are written.
        prog["last_completed_month"] = m
        prog["newest_loaded_at"] = later(prog["newest_loaded_at"], newest)
        progress.write(name, prog)
        total += rows
        print(f"{name}: month {m} | pages {pages} | rows {rows}")

    # Rows without a call date belong to no month: fetch them once (X06, P17).
    # They are kept for quarantine, so only the undated key columns are required here.
    if not prog["null_dates_completed"]:
        pages, newest = fetch_and_write(client, writer, ds, f"{col} IS NULL", order,
                                        "backfill/undated", "undated", schema,
                                        key_columns=schema.undated_key_columns(col))
        key, rows = writer.flush_manifest("backfill/undated.jsonl")
        prog["null_dates_completed"] = True
        prog["newest_loaded_at"] = later(prog["newest_loaded_at"], newest)
        progress.write(name, prog)
        total += rows
        print(f"{name}: undated | pages {pages} | rows {rows}")

    # Only now is the full history loaded: write the watermark, mark complete.
    wm_store.write(name, prog["newest_loaded_at"])
    prog["status"] = "complete"
    progress.write(name, prog)
    print(f"{name}: BACKFILL COMPLETE | watermark -> {prog['newest_loaded_at']}")
    return with_schema_warnings({"rows_in": total, "rows_out": total, "watermark_before": None,
                                 "watermark_after": prog["newest_loaded_at"],
                                 "source_run_id": run_id}, schema)


def main():
    parser = argparse.ArgumentParser(description="SODA API → S3 Bronze ingestion")
    parser.add_argument("--source", help="only this dataset (e.g. police)")
    parser.add_argument("--months", nargs="+", help="TEST: only these months (YYYY-MM)")
    args = parser.parse_args()

    config = load_config()                                     # also loads .env
    bucket = config["aws"]["bucket"]
    client = SodaClient(config["soda"]["base_url"], config["soda"]["app_token"])
    wm_store = S3WatermarkStore(bucket, config["state"]["s3_prefix"])
    progress = S3BackfillProgress(bucket, config["state"]["s3_prefix"])

    now = datetime.now(timezone.utc)
    run_id, load_date = now.strftime("%Y%m%dT%H%MZ"), now.strftime("%Y-%m-%d")

    for name, ds in config["datasets"].items():
        if args.source and name != args.source:
            continue
        writer = S3BronzeWriter(bucket, name, run_id, load_date)
        schema = SchemaCheck.from_config(config, name)
        calls_before = client.calls
        log_event("ingest_start", f"{name}: ingest started", source=name, source_run_id=run_id)
        try:
            old = wm_store.read(name)
            if old is not None and not args.months:
                metrics = run_incremental(name, ds, client, wm_store, writer, run_id,
                                          load_date, old, schema)
            else:
                metrics = run_backfill(name, ds, client, wm_store, progress, writer, run_id,
                                       args.months, schema)
        except Exception as error:
            log_event("ingest_failed", f"{name}: ingest failed", level="ERROR", source=name,
                      source_run_id=run_id, reason=short_error(error))
            raise
        if metrics is not None:
            metrics["api_calls"] = client.calls - calls_before
            record_step_metrics(name, **metrics)
            log_event("ingest_summary", f"{name}: ingest done", source=name, **metrics)


if __name__ == "__main__":
    main()
