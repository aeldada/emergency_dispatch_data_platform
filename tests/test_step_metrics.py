"""Stage 11 tests T11-20 … T11-24: what the pipeline steps report to the run log.
Host pytest; no network, no database (HTTP, S3 and Postgres are faked)."""

import json

import requests

from src import soda_client
from src.bronze import ingest
from src.bronze import weather_ingest as wi
from src.localwarehouse import load_s3_to_postgres as loader
from tests.test_weather_ingest import NOW, WCFG, FakeClient, FakeStore, FakeWriter


class FakeResponse:
    def __init__(self, status, body=None):
        self.status_code, self._body = status, body

    def json(self):
        return self._body

    def raise_for_status(self):
        pass


def test_t11_20_soda_client_counts_every_request_including_retries(monkeypatch):
    """Input: HTTP 503, then 200 with one row. Expected: calls == 2 (decision 6)."""
    monkeypatch.setattr(soda_client.time, "sleep", lambda s: None)
    client = soda_client.SodaClient("https://data.sf.gov", "t")
    answers = iter([FakeResponse(503), FakeResponse(200, [{"a": 1}])])
    monkeypatch.setattr(client._session, "get", lambda *a, **k: next(answers))
    assert list(client.fetch_where("x", "1=1", "a")) == [[{"a": 1}]]
    assert client.calls == 2


class SodaFake:
    def fetch_since(self, dataset_id, since, key):
        yield [{"data_loaded_at": "2026-12-02T06:00:00.000"}, {"data_loaded_at": None}]
        yield [{"data_loaded_at": "2026-12-02T07:00:00.000"}]


def test_t11_21_soda_incremental_returns_its_metrics():
    """Input: 2 pages, 3 rows, watermark 2026-12-01T00:00. Expected: rows_in = rows_out = 3,
    watermark before/after, source_run_id = the ingest run id."""
    ds = {"id": "x", "overlap_days": 2, "key": "cad_number"}
    store, writer = FakeStore("2026-12-01T00:00:00.000"), FakeWriter()
    metrics = ingest.run_incremental("police", ds, SodaFake(), store, writer, "R7",
                                     "2026-12-02", store.value)
    assert metrics == {"rows_in": 3, "rows_out": 3, "watermark_before": "2026-12-01T00:00:00.000",
                       "watermark_after": "2026-12-02T07:00:00.000", "source_run_id": "R7"}


def test_t11_22_weather_history_rows_in_counts_dropped_future_hours():
    """Input: 2 hours returned, 1 after the fetch time. Expected: rows_in 2, rows_out 1."""
    store = FakeStore("2017-02-27T23:00:00Z")
    metrics = wi.run_history_incremental(WCFG, FakeClient(), FakeWriter(), store, "R1",
                                         "2017-03-01", store.value, NOW)
    assert metrics == {"rows_in": 2, "rows_out": 1, "watermark_before": "2017-02-27T23:00:00Z",
                       "watermark_after": "2017-03-01T10:00:00Z", "source_run_id": "R1"}


def test_t11_23_weather_forecast_metrics_have_no_watermark():
    """Input: one forecast download of 2 hours. Expected: rows 2 / 2, no watermark keys."""
    metrics = wi.run_forecast(WCFG, FakeClient(), FakeWriter(), "R1", "2017-03-01", NOW)
    assert metrics == {"rows_in": 2, "rows_out": 2, "source_run_id": "R1"}


def test_t11_24_loader_writes_one_metric_row_per_source(monkeypatch, capsys):
    """Input: loader main for all four sources (S3 and Postgres faked), inside an Airflow attempt.
    Expected: four metric writes, source = each data source, rows_out only (no status), and one
    JSON load_summary line per source next to the existing plain log lines."""
    monkeypatch.setenv("PIPELINE_RUN_ID", "r1")
    monkeypatch.setenv("PIPELINE_ATTEMPT", "1")
    monkeypatch.setenv("PIPELINE_STEP", "load_to_postgres")
    monkeypatch.setattr(loader, "load_config", lambda: {"aws": {"bucket": "b", "region": "r"}})
    monkeypatch.setattr(loader.boto3, "client", lambda *a, **k: object())

    class Conn:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    monkeypatch.setattr(loader, "pg_connect", lambda: Conn())
    monkeypatch.setattr(loader, "ensure_schema", lambda conn: None)
    sizes = {"fire_ems": 5, "police": 6, "weather_history": 7, "weather_forecast": 0}
    monkeypatch.setattr(loader, "load_source", lambda conn, s3, bucket, source: {
        "files": 1, "loaded": int(sizes[source] > 0), "skipped": int(sizes[source] == 0),
        "rows": sizes[source]})
    written = []
    monkeypatch.setattr(loader, "record_step_metrics",
                        lambda source, **m: written.append((source, m)) or True)
    loader.main([])
    assert written == [(s, {"rows_out": n}) for s, n in sizes.items()]
    lines = [json.loads(l) for l in capsys.readouterr().out.splitlines() if l.startswith("{")]
    summaries = [l for l in lines if l["event"] == "load_summary"]
    assert [(l["source"], l["rows_out"], l["step"]) for l in summaries] == [
        (s, n, "load_to_postgres") for s, n in sizes.items()]
