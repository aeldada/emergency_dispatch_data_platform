"""Tests for src/bronze/weather_ingest.py. No network: HTTP and S3 are faked."""

from datetime import date, datetime, timezone

import pytest

from src.bronze import weather_ingest as wi
from src.bronze.schema_check import SchemaCheck

VARS = ["precipitation", "wind_gusts_10m", "temperature_2m", "wind_speed_10m"]
WCFG = {
    "history_url": "https://archive.example/v1/archive",
    "forecast_url": "https://forecast.example/v1/forecast",
    "latitude": 37.7749, "longitude": -122.4194, "timezone": "GMT",
    "overlap_days": 7, "hourly_variables": VARS,
    "backfill_start_year": 2015, "forecast_days": 7,
}
NOW = datetime(2017, 3, 1, 10, 29, 31, tzinfo=timezone.utc)


def weather_schema(source="weather_history"):
    """The weather schema check as built from config: key columns time + VARS."""
    return SchemaCheck(source, ["time"] + VARS, [])


def payload(times):
    n = len(times)
    return {
        "latitude": 37.785587, "longitude": -122.40964, "elevation": 18.0,
        "utc_offset_seconds": 0,
        "hourly": {"time": times, "precipitation": [0.1] * n, "wind_gusts_10m": [20.0] * n,
                   "temperature_2m": [12.5] * n, "wind_speed_10m": [9.0] * n},
    }


class FakeClient:
    """Records each request; answers with two hours ending at the request's end_date."""

    def __init__(self):
        self.calls = 0
        self.requests = []

    def get(self, url, params):
        self.calls += 1
        self.requests.append((url, params))
        end = params.get("end_date", "2017-03-01")
        return payload([f"{end}T10:00", f"{end}T11:00"])   # 11:00 is after NOW on NOW's day


class FakeWriter:
    def __init__(self, fail_on_write=False):
        self.files, self.manifests = [], []
        self.fail_on_write = fail_on_write

    def write_file(self, rows, prefix, filename, window, api_calls=None):
        if self.fail_on_write:
            raise RuntimeError("S3 put failed")
        key = f"raw/x/{prefix}/{filename}"
        self.files.append((key, rows, api_calls))
        return key

    def write_page(self, rows, prefix, page_no, window, api_calls=None):
        return self.write_file(rows, prefix, f"page_{page_no:04d}.json", window, api_calls)

    def flush_manifest(self, key, clear=True):
        self.manifests.append(key)
        return f"manifests/x/{key}", sum(len(f[1]) for f in self.files)


class FakeStore:
    def __init__(self, value=None):
        self.value, self.writes = value, []

    def read(self, source):
        return self.value

    def write(self, source, value):
        self.value = value
        self.writes.append(value)


def test_to_rows_converts_columns_to_one_row_per_hour():
    rows = wi.to_rows(payload(["2025-01-01T00:00", "2025-01-01T01:00"]), VARS, NOW, "R1")

    assert len(rows) == 2
    assert rows[0] == {
        "hour_utc": "2025-01-01T00:00:00Z", "precipitation": 0.1, "wind_gusts_10m": 20.0,
        "temperature_2m": 12.5, "wind_speed_10m": 9.0,
        "fetched_at_utc": "2017-03-01T10:29:31Z",
        "grid_latitude": 37.785587, "grid_longitude": -122.40964, "grid_elevation": 18.0,
        "run_id": "R1",
    }
    assert rows[1]["hour_utc"] == "2025-01-01T01:00:00Z"


def test_to_rows_rejects_non_utc_answer():
    p = payload(["2025-01-01T00:00"])
    p["utc_offset_seconds"] = -28800
    with pytest.raises(ValueError):
        wi.to_rows(p, VARS, NOW, "R1")


def test_future_hours_are_dropped():
    rows = wi.to_rows(payload(["2017-03-01T10:00", "2017-03-01T11:00"]), VARS, NOW, "R1")

    kept = wi.drop_future_hours(rows, NOW)

    assert [r["hour_utc"] for r in kept] == ["2017-03-01T10:00:00Z"]


def test_request_window_is_watermark_minus_overlap_days():
    client, writer, store = FakeClient(), FakeWriter(), FakeStore("2017-02-27T23:00:00Z")

    wi.run_history_incremental(WCFG, client, writer, store, "R1", "2017-03-01",
                               store.value, NOW, weather_schema())

    _, params = client.requests[0]
    assert params["start_date"] == "2017-02-20"
    assert params["end_date"] == "2017-03-01"
    assert "models" not in params
    assert store.writes == ["2017-03-01T10:00:00Z"]       # newest saved hour, not 11:00
    assert writer.files[0][0].endswith("load_date=2017-03-01/run_R1/page_0001.json")
    assert writer.files[0][2] == 1                          # api_calls in the manifest line


def test_watermark_not_moved_when_save_fails():
    client, writer = FakeClient(), FakeWriter(fail_on_write=True)
    store = FakeStore("2017-02-27T23:00:00Z")

    with pytest.raises(RuntimeError):
        wi.run_history_incremental(WCFG, client, writer, store, "R1", "2017-03-01",
                                   store.value, NOW, weather_schema())

    assert store.writes == []
    assert writer.manifests == []


def test_backfill_watermark_not_written_when_a_year_fails():
    client, progress, store = FakeClient(), FakeStore(), FakeStore()

    with pytest.raises(RuntimeError):
        wi.run_history_backfill(WCFG, client, FakeWriter(fail_on_write=True), progress,
                                store, "R1", NOW, weather_schema())

    assert store.writes == []


def test_backfill_resumes_at_next_unsaved_year():
    saved_2015 = {"file": "f", "rows": 8760, "end_date": "2015-12-31",
                  "newest_hour_utc": "2015-12-31T23:00:00Z"}
    progress = FakeStore({"source": wi.HISTORY, "backfill_start_year": 2015,
                          "years_saved": {"2015": saved_2015}, "status": "running"})
    client, writer, store = FakeClient(), FakeWriter(), FakeStore()

    wi.run_history_backfill(WCFG, client, writer, progress, store, "R2", NOW, weather_schema())

    asked = [(p["start_date"], p["end_date"]) for _, p in client.requests]
    assert asked == [("2016-01-01", "2016-12-31"), ("2017-01-01", "2017-03-01")]
    assert [f[0].rsplit("/", 1)[1] for f in writer.files] == ["year=2016.json", "year=2017.json"]
    assert all("backfill/run_R2/" in f[0] for f in writer.files)
    assert writer.manifests == ["run_R2.jsonl", "run_R2.jsonl"]
    assert store.writes == ["2017-03-01T10:00:00Z"]       # written once, at the end
    assert progress.value["status"] == "complete"
    assert set(progress.value["years_saved"]) == {"2015", "2016", "2017"}


def test_backfill_redoes_a_past_year_saved_before_it_ended():
    partial_2016 = {"file": "f", "rows": 10, "end_date": "2016-06-30",
                    "newest_hour_utc": "2016-06-30T23:00:00Z"}
    done_2015 = {"file": "f", "rows": 8760, "end_date": "2015-12-31",
                 "newest_hour_utc": "2015-12-31T23:00:00Z"}
    progress = FakeStore({"source": wi.HISTORY, "backfill_start_year": 2015,
                          "years_saved": {"2015": done_2015, "2016": partial_2016},
                          "status": "running"})
    client = FakeClient()

    wi.run_history_backfill(WCFG, client, FakeWriter(), progress, FakeStore(), "R3", NOW, weather_schema())

    assert [p["start_date"] for _, p in client.requests] == ["2016-01-01", "2017-01-01"]


def test_forecast_keeps_all_hours_and_writes_no_watermark():
    client, writer = FakeClient(), FakeWriter()

    wi.run_forecast(WCFG, client, writer, "R1", "2017-03-01", NOW, weather_schema())

    _, params = client.requests[0]
    assert params["forecast_days"] == 7
    assert len(writer.files[0][1]) == 2
    assert writer.manifests == ["run_R1.jsonl"]


def test_client_counts_retries_as_api_calls(monkeypatch):
    class Resp:
        def __init__(self, status):
            self.status_code = status

        def raise_for_status(self):
            pass

        def json(self):
            return {"ok": True}

    answers = iter([Resp(503), Resp(200)])
    client = wi.OpenMeteoClient(sleep=lambda s: None)
    monkeypatch.setattr(client._session, "get", lambda *a, **k: next(answers))

    assert client.get("https://x", {}) == {"ok": True}
    assert client.calls == 2


def test_history_window_start_crosses_month():
    assert wi.history_window_start("2025-03-03T05:00:00Z", 7) == date(2025, 2, 24)
