"""Tests for the source schema check at ingest (src/bronze/schema_check.py and its use in
src/bronze/ingest.py and src/bronze/weather_ingest.py). No network: API, S3 and the
watermark store are faked."""

import json
from pathlib import Path

import pytest
import yaml

from src.bronze import ingest
from src.bronze import weather_ingest as wi
from src.bronze.schema_check import WARNING_MAX_CHARS, SchemaCheck, SchemaError
from tests.test_weather_ingest import (NOW, VARS, WCFG, FakeClient, FakeStore, FakeWriter,
                                       payload, weather_schema)

REPO = Path(__file__).resolve().parents[1]
OLD_WATERMARK = "2026-12-01T00:00:00.000"
POLICE_DS = {"id": "2zdj-bwza", "overlap_days": 2, "key": "cad_number",
             "date_column": "received_datetime"}


def police_schema():
    """A small police check: three key columns, two non-key columns."""
    return SchemaCheck("police", ["cad_number", "data_loaded_at", "received_datetime"],
                       ["disposition", "dup_cad_number"])


def police_row(n, **extra):
    """One police row with every key column and the non-key column disposition."""
    row = {"cad_number": str(n), "data_loaded_at": f"2026-12-02T0{n}:00:00.000",
           "received_datetime": "2026-12-01T10:00:00.000", "disposition": "HAN"}
    row.update(extra)
    return row


class FakeSoda:
    """Answers every fetch with the given pages (lists of rows)."""

    def __init__(self, *pages):
        self.pages = pages

    def fetch_since(self, dataset_id, since, order_key):
        yield from self.pages

    def fetch_where(self, dataset_id, where, order):
        yield from self.pages


def run_police_incremental(*pages, schema=None):
    """run_incremental for police with the given pages; returns (metrics, writer, store)."""
    store, writer = FakeStore(OLD_WATERMARK), FakeWriter()
    metrics = ingest.run_incremental("police", POLICE_DS, FakeSoda(*pages), store, writer,
                                     "R1", "2026-12-02", store.value, schema or police_schema())
    return metrics, writer, store


def schema_warning_lines(capsys):
    lines = [json.loads(line) for line in capsys.readouterr().out.splitlines()
             if line.startswith("{")]
    return [line for line in lines if line["event"] == "schema_warning"]


# ---- the five owner cases -----------------------------------------------------------

def test_added_column_gives_a_warning_and_the_run_continues(capsys):
    """Input: one page whose rows carry a column not in the list (new_field).
    Expected: files, manifest and watermark written as usual; one JSON warning line;
    the run log metrics carry the warning."""
    metrics, writer, store = run_police_incremental(
        [police_row(1, dup_cad_number="1", new_field="x"), police_row(2)])

    assert len(writer.files) == 1 and writer.manifests == ["run_R1.jsonl"]
    assert store.writes == ["2026-12-02T02:00:00.000"]
    (line,) = schema_warning_lines(capsys)
    assert (line["level"], line["source"], line["added"], line["missing"]) == (
        "WARNING", "police", ["new_field"], [])
    assert metrics["schema_warnings"] == "2026-11-29T00:00:00.000: added: new_field"


def test_non_key_column_missing_from_every_row_gives_a_warning(capsys):
    """Input: no row of the batch has dup_cad_number. Expected: warning, run continues."""
    metrics, writer, store = run_police_incremental([police_row(1), police_row(2)])

    assert store.writes == ["2026-12-02T02:00:00.000"]
    (line,) = schema_warning_lines(capsys)
    assert (line["added"], line["missing"]) == ([], ["dup_cad_number"])
    assert metrics["schema_warnings"].endswith("missing in every row: dup_cad_number")


def test_key_column_missing_stops_the_task_with_nothing_written():
    """Demonstrated failure. Input: the first page has no received_datetime in any row.
    Expected: SchemaError naming the column; no file, no manifest; watermark unchanged."""
    page = [{k: v for k, v in police_row(n).items() if k != "received_datetime"}
            for n in (1, 2)]

    store, writer = FakeStore(OLD_WATERMARK), FakeWriter()
    with pytest.raises(SchemaError, match="received_datetime"):
        ingest.run_incremental("police", POLICE_DS, FakeSoda(page), store, writer, "R1",
                               "2026-12-02", store.value, police_schema())

    assert writer.files == [] and writer.manifests == []
    assert store.writes == [] and store.value == OLD_WATERMARK


def test_fields_left_out_of_single_rows_give_no_false_alarm(capsys):
    """Input: SODA leaves empty fields out per row: one row lacks received_datetime (key),
    the other lacks disposition, only one has dup_cad_number. Every column appears in at
    least one row. Expected: no stop, no warning."""
    first = police_row(1, dup_cad_number="1")
    second = {k: v for k, v in police_row(2).items() if k != "disposition"}
    del first["received_datetime"]

    metrics, writer, _ = run_police_incremental([first, second])

    assert len(writer.files) == 1
    assert schema_warning_lines(capsys) == []
    assert "schema_warnings" not in metrics


def test_batch_with_zero_rows_is_not_checked(capsys):
    """Input: the API returns no rows. Expected: no error, no warning; manifest and
    watermark as before this change (0 rows, watermark kept)."""
    metrics, writer, store = run_police_incremental()

    assert writer.files == [] and writer.manifests == ["run_R1.jsonl"]
    assert store.writes == [OLD_WATERMARK]
    assert schema_warning_lines(capsys) == []
    assert "schema_warnings" not in metrics
    check = police_schema()
    check.check_page([], "w")                       # an empty page on its own: no check
    assert check.finish_batch("w") is None


# ---- batch rules ----------------------------------------------------------------------

def test_non_key_columns_are_judged_over_the_whole_batch_not_per_page(capsys):
    """Input: two pages; only page 1 has dup_cad_number. Expected: no warning."""
    run_police_incremental([police_row(1, dup_cad_number="1")], [police_row(2)])

    assert schema_warning_lines(capsys) == []


def test_key_column_missing_on_a_later_page_stops_before_that_page():
    """Input: page 1 complete, page 2 without cad_number. Expected: page 1 written (pages
    are checked one by one), page 2 not; no manifest, watermark unchanged."""
    page_2 = [{k: v for k, v in police_row(2).items() if k != "cad_number"}]

    store, writer = FakeStore(OLD_WATERMARK), FakeWriter()
    with pytest.raises(SchemaError, match="cad_number"):
        ingest.run_incremental("police", POLICE_DS,
                               FakeSoda([police_row(1, dup_cad_number="1")], page_2),
                               store, writer, "R1", "2026-12-02", store.value, police_schema())

    assert [f[0].rsplit("/", 1)[1] for f in writer.files] == ["page_0001.json"]
    assert writer.manifests == [] and store.writes == []


def test_undated_window_without_undated_key_drops_only_the_date_column(capsys):
    """Input: a source without undated_key (as fire_ems); undated rows without
    received_datetime (empty by definition). Expected: written, no stop; the date column
    is not reported as missing."""
    row = {k: v for k, v in police_row(1, dup_cad_number="1").items()
           if k != "received_datetime"}
    check = police_schema()

    pages, _ = ingest.fetch_and_write(FakeSoda([row]), FakeWriter(), POLICE_DS,
                                      "received_datetime IS NULL", "cad_number",
                                      "backfill/undated", "undated", check,
                                      key_columns=check.undated_key_columns("received_datetime"))

    assert check.undated_key_columns("received_datetime") == ["cad_number", "data_loaded_at"]
    assert pages == 1
    assert schema_warning_lines(capsys) == []


# The one row of the real police undated page (a file trailer, not a call).
POLICE_UNDATED_ROW = {"cad_number": "Completion time: 2025-03-11T11:42:36.8650337-07:00",
                      "data_as_of": "2025-03-11T11:42:36.000",
                      "data_loaded_at": "2026-09-18T14:01:21.692",
                      "data_updated_at": "2026-09-18T13:42:49.714",
                      "source_filename": "closecall2025-03-11_10-58-00.txt"}


def police_config_check():
    return SchemaCheck.from_config(load_project_config(), "police")


def undated_police_page(row, check):
    writer = FakeWriter()
    ingest.fetch_and_write(FakeSoda([row]), writer, POLICE_DS, "received_datetime IS NULL",
                           "cad_number", "backfill/undated", "undated", check,
                           key_columns=check.undated_key_columns("received_datetime"))
    return writer


def test_police_undated_window_requires_only_cad_number_and_data_loaded_at(capsys):
    """Input: the real police undated row (5 fields, no agency, onview_flag, dispatch or
    onscene time), config's police check. Expected: written for quarantine, no stop; the
    absent non-key columns give one warning; key columns are not reported as missing."""
    check = police_config_check()

    writer = undated_police_page(POLICE_UNDATED_ROW, check)

    assert len(writer.files) == 1
    (line,) = schema_warning_lines(capsys)
    assert line["window"] == "undated" and line["added"] == []
    assert "call_type_final" in line["missing"]
    assert not set(line["missing"]) & set(check.key_columns)


@pytest.mark.parametrize("column", ["cad_number", "data_loaded_at"])
def test_police_undated_window_still_stops_without_its_undated_key(column):
    """Input: the police undated row without cad_number or data_loaded_at.
    Expected: SchemaError, nothing written."""
    row = {k: v for k, v in POLICE_UNDATED_ROW.items() if k != column}
    check = police_config_check()

    with pytest.raises(SchemaError, match=column):
        undated_police_page(row, check)


def test_undated_key_must_be_part_of_the_key_list():
    with pytest.raises(ValueError, match="undated_key"):
        SchemaCheck("police", ["cad_number"], [], undated_key_columns=["agency"])


def test_date_column_is_still_a_key_column_in_month_windows():
    """Input: a backfill month page without received_datetime. Expected: SchemaError."""
    row = {k: v for k, v in police_row(1).items() if k != "received_datetime"}
    writer = FakeWriter()

    with pytest.raises(SchemaError):
        ingest.fetch_and_write(FakeSoda([row]), writer, POLICE_DS, "w", "cad_number",
                               "backfill/month=2025-01", "2025-01", police_schema())
    assert writer.files == []


def test_each_backfill_month_is_its_own_batch(capsys):
    """Input: month 2005-03 without dup_cad_number (as fire months before 2010-07 are without
    call_type_group), month 2025-01 with it. Expected: one warning, labelled with its month."""
    check = police_schema()
    for month, row in (("2005-03", police_row(1)), ("2025-01", police_row(2, dup_cad_number="2"))):
        ingest.fetch_and_write(FakeSoda([row]), FakeWriter(), POLICE_DS, "w", "cad_number",
                               f"backfill/month={month}", month, check)

    assert [line["window"] for line in schema_warning_lines(capsys)] == ["2005-03"]
    assert check.warning_text == "2005-03: missing in every row: dup_cad_number"


def test_warning_text_is_capped_for_the_run_log():
    """Input: 200 months, each without dup_cad_number. Expected: at most 500 characters,
    ending with the number of batches that differed."""
    check = police_schema()
    for n in range(200):
        check.check_page([police_row(1)], f"m{n}")
        check.finish_batch(f"m{n}")

    assert len(check.warning_text) <= WARNING_MAX_CHARS
    assert check.warning_text.endswith("(200 batches differ)")


def test_a_column_cannot_be_key_and_non_key():
    with pytest.raises(ValueError, match="rowid"):
        SchemaCheck("fire_ems", ["rowid"], ["rowid"])


# ---- weather ------------------------------------------------------------------------

def test_weather_answer_without_a_variable_stops_with_nothing_written():
    """Input: the archive answer has no wind_gusts_10m array. Expected: SchemaError before
    conversion; no file, no manifest, watermark unchanged."""
    class ClientWithoutGusts(FakeClient):
        def get(self, url, params):
            answer = super().get(url, params)
            del answer["hourly"]["wind_gusts_10m"]
            return answer

    store, writer = FakeStore("2017-02-27T23:00:00Z"), FakeWriter()
    with pytest.raises(SchemaError, match="wind_gusts_10m"):
        wi.run_history_incremental(WCFG, ClientWithoutGusts(), writer, store, "R1",
                                   "2017-03-01", store.value, NOW, weather_schema())

    assert writer.files == [] and writer.manifests == [] and store.writes == []


def test_weather_answer_with_an_extra_array_gives_a_warning(capsys):
    """Input: the forecast answer has an unrequested array (snowfall).
    Expected: file and manifest written; one warning; metrics carry it."""
    class ClientWithSnow(FakeClient):
        def get(self, url, params):
            answer = super().get(url, params)
            answer["hourly"]["snowfall"] = [0.0, 0.0]
            return answer

    writer = FakeWriter()
    metrics = wi.run_forecast(WCFG, ClientWithSnow(), writer, "R1", "2017-03-01", NOW,
                              weather_schema("weather_forecast"))

    assert writer.manifests == ["run_R1.jsonl"]
    (line,) = schema_warning_lines(capsys)
    assert (line["source"], line["added"]) == ("weather_forecast", ["snowfall"])
    assert metrics["schema_warnings"] == "forecast_days=7: added: snowfall"


def test_weather_answer_with_every_variable_passes(capsys):
    check = weather_schema()
    wi.check_payload(check, payload(["2017-03-01T10:00"]), "w")
    assert check.warning_text is None and schema_warning_lines(capsys) == []


# ---- config -------------------------------------------------------------------------

def load_project_config():
    return yaml.safe_load((REPO / "config" / "config.yaml").read_text())


def test_config_lists_every_source_and_weather_keys_come_from_hourly_variables():
    """Expected: an entry per source; fire_ems/police have the agreed key columns; the
    weather key columns are 'time' + weather.hourly_variables."""
    config = load_project_config()
    checks = {s: SchemaCheck.from_config(config, s)
              for s in ("fire_ems", "police", "weather_history", "weather_forecast")}

    assert checks["fire_ems"].key_columns == [
        "rowid", "call_number", "unit_id", "data_loaded_at", "received_dttm",
        "call_type", "dispatch_dttm", "on_scene_dttm"]
    assert checks["police"].key_columns == [
        "cad_number", "data_loaded_at", "received_datetime",
        "onview_flag", "agency", "dispatch_datetime", "onscene_datetime"]
    for source in ("weather_history", "weather_forecast"):
        assert checks[source].key_columns == ["time"] + config["weather"]["hourly_variables"]
        assert checks[source].other_columns == []
    assert VARS == config["weather"]["hourly_variables"]
    assert checks["police"].undated_key == ["cad_number", "data_loaded_at"]
    assert checks["fire_ems"].undated_key is None          # fire: all keys but the date column
    assert checks["fire_ems"].undated_key_columns("received_dttm") == [
        "rowid", "call_number", "unit_id", "data_loaded_at",
        "call_type", "dispatch_dttm", "on_scene_dttm"]


def test_config_key_columns_include_the_ingest_columns_and_date_column():
    """The dataset's dedup key, incremental column and date column are key columns."""
    config = load_project_config()
    for source, ds in config["datasets"].items():
        key = config["expected_columns"][source]["key"]
        assert {ds["key"], ds["incremental_column"], ds["date_column"]} <= set(key)
