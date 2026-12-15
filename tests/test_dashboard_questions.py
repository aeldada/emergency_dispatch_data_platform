"""Tests for the dashboard manifest, the question SQL files and the Metabase setup script."""

import itertools
import re

import pytest

from dashboard import setup_metabase
from dashboard.manifest import (
    QUESTIONS_DIR,
    item_tab,
    load_manifest,
    question_variables,
    relations_read,
    render_with_defaults,
)

ALLOWED_SCHEMAS = {"marts", "ops"}
HEALTH_TAB = "Pipeline health"
# The expected-calls questions show the outlook from today (San Francisco local date): the
# only questions that may use now().
OUTLOOK_QUESTIONS = {"key_numbers/expected_calls_next_7_days.sql", "expected_calls/expected_calls_per_day.sql",
                     "expected_calls/outlook_dates.sql"}
SF_TODAY = "(now() at time zone 'America/Los_Angeles')::date"
HEALTH_READS = {"ops.pipeline_status", "ops.pipeline_run_status", "ops.pipeline_health",
                "ops.pipeline_run_row_count", "ops.dbt_node_result", "marts.mart_outlook_accuracy_kpi"}


@pytest.fixture(scope="module")
def manifest():
    return load_manifest()


def all_cards(manifest):
    return [(page, card) for page in manifest["dashboards"] for card in page["cards"]]


def test_every_question_file_is_on_a_page_once(manifest):
    on_pages = [card["file"] for _, card in all_cards(manifest)]
    on_disk = sorted(str(p.relative_to(QUESTIONS_DIR)) for p in QUESTIONS_DIR.rglob("*.sql"))
    assert sorted(on_pages) == on_disk
    assert len(on_pages) == len(set(on_pages))


def test_question_titles_are_unique(manifest):
    titles = [card["title"] for _, card in all_cards(manifest)]
    assert len(titles) == len(set(titles))


def test_page_reads_only_marts_and_ops(manifest):
    for page in manifest["dashboards"]:
        for relation in page["reads"]:
            assert relation.split(".")[0] in ALLOWED_SCHEMAS, f"{page['name']} reads {relation}"


def test_questions_read_only_what_their_page_declares(manifest):
    for page, card in all_cards(manifest):
        read = relations_read(card["sql"])
        assert read, f"{card['file']} reads no mart"
        assert read <= set(page["reads"]), f"{card['file']} reads {read - set(page['reads'])}"


def test_filter_value_queries_read_only_what_their_page_declares(manifest):
    for page in manifest["dashboards"]:
        for flt in page["filters"]:
            if "values_sql" in flt:
                assert relations_read(flt["values_sql"]) <= set(page["reads"])


def test_every_variable_has_a_filter_and_required_ones_a_default(manifest):
    for page, card in all_cards(manifest):
        filters = {f["name"]: f for f in page["filters"]}
        for name, required in question_variables(card["sql"]).items():
            assert name in filters, f"{card['file']}: no filter for {{{{{name}}}}}"
            if required:
                assert filters[name].get("default") is not None, f"{card['file']}: {name} needs a default"


def test_questions_render_to_plain_sql(manifest):
    for page, card in all_cards(manifest):
        sql = render_with_defaults(card["sql"], page["filters"])
        assert "{{" not in sql and "[[" not in sql, card["file"]


def test_questions_only_select():
    forbidden = ("insert ", "update ", "delete ", "truncate ", "create ", "drop ", "alter ", "grant ")
    for path in QUESTIONS_DIR.rglob("*.sql"):
        code = " ".join(line.split("--")[0] for line in path.read_text().lower().splitlines())
        assert not any(word in code for word in forbidden), path.name


def test_variable_inside_optional_block_is_optional():
    sql = "select 1 from marts.x where a = {{department}} [[and b = {{service}}]]"
    assert question_variables(sql) == {"department": True, "service": False}


def test_render_quotes_text_and_drops_optional_blocks():
    sql = "select 1 from marts.x where a = {{area}} and y >= {{from_year}} [[and b = {{service}}]]"
    filters = [
        {"name": "area", "type": "text", "default": "O'Farrell"},
        {"name": "from_year", "type": "number", "default": 2024},
        {"name": "service", "type": "text"},
    ]
    assert render_with_defaults(sql, filters) == "select 1 from marts.x where a = 'O''Farrell' and y >= 2024 "


def test_relations_read_ignores_comments_and_columns():
    sql = "-- reads gold.fct_fire_call\nselect d.area from marts.mart_demand_hourly d"
    assert relations_read(sql) == {"marts.mart_demand_hourly"}


class FakeMetabase:
    """In-memory stand-in for the Metabase API endpoints the setup script uses."""

    def __init__(self):
        self.ids = itertools.count(1)
        self.databases, self.collections, self.cards, self.dashboards = {}, {}, {}, {}
        self.posts = []

    def get(self, path):
        if path == "/database":
            return {"data": list(self.databases.values())}
        if path == "/collection":
            return list(self.collections.values())
        if path.startswith("/collection/"):
            collection_id = int(path.split("/")[2])
            store = self.cards if "models=card" in path else self.dashboards
            return {"data": [item for item in store.values()
                             if item["collection_id"] == collection_id and not item.get("archived")]}
        if path.startswith("/dashboard/"):
            return self.dashboards[int(path.split("/")[2])]
        raise AssertionError(path)

    def post(self, path, body):
        self.posts.append(path)
        if path == "/dataset":
            return {"data": {"rows": [["Citywide"], ["Mission"]]}}
        item = {"id": next(self.ids), **body}
        store = {"/database": self.databases, "/collection": self.collections,
                 "/card": self.cards, "/dashboard": self.dashboards}[path]
        store[item["id"]] = item
        return item

    def put(self, path, body):
        kind, item_id = path.strip("/").split("/")
        store = {"database": self.databases, "card": self.cards, "dashboard": self.dashboards}[kind]
        item = store[int(item_id)]
        if kind == "dashboard" and "dashcards" in body:
            # As Metabase does: a dashboard card that is not in the new list is deleted, together
            # with the filters placed on it; new cards (negative ids) get real ids.
            # New tabs (negative ids) get real ids; cards pointing at a negative tab id follow it.
            new_tab_ids = {t["id"]: next(self.ids) for t in body.get("tabs", []) if t["id"] < 0}
            tabs = [{**t, "id": new_tab_ids.get(t["id"], t["id"])} for t in body.get("tabs", item.get("tabs", []))]
            body = {**body, "tabs": tabs,
                    "dashcards": [{**dc, "dashboard_tab_id": new_tab_ids.get(dc.get("dashboard_tab_id"),
                                                                             dc.get("dashboard_tab_id"))}
                                  for dc in body["dashcards"]]}
            kept = {dc["id"] for dc in body["dashcards"]}
            removed_filters = {pid for dc in item.get("dashcards", []) if dc["id"] not in kept
                               for pid in dc.get("inline_parameters") or []}
            dashcards = [{**dc, "id": dc["id"] if dc["id"] > 0 else next(self.ids)} for dc in body["dashcards"]]
            parameters = [p for p in body.get("parameters", item.get("parameters", []))
                          if p["id"] not in removed_filters]
            item.update({**body, "dashcards": dashcards, "parameters": parameters})
            return
        item.update(body)


def run_setup(fake, manifest):
    database_id = setup_metabase.ensure_database(fake, manifest["database_name"], "warehouse", "secret")
    collection_id = setup_metabase.ensure_collection(fake, manifest["collection"])
    setup_metabase.ensure_dashboards(fake, manifest, database_id, collection_id)
    setup_metabase.archive_unlisted(fake, manifest, collection_id)


def test_setup_twice_creates_nothing_new(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    counts = (len(fake.databases), len(fake.collections), len(fake.cards), len(fake.dashboards))
    run_setup(fake, manifest)
    assert (len(fake.databases), len(fake.collections), len(fake.cards), len(fake.dashboards)) == counts
    assert counts == (1, 1, len(all_cards(manifest)), len(manifest["dashboards"]))


def test_setup_connects_as_reader_to_marts_and_ops_only(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (database,) = fake.databases.values()
    assert database["details"]["user"] == "dashboard_reader"
    assert database["details"]["schema-filters-patterns"] == "marts,ops"


def test_every_dashboard_filter_reaches_the_cards_that_use_it(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    for dashboard in fake.dashboards.values():
        parameter_ids = {p["id"] for p in dashboard["parameters"]}
        for dashcard in dashboard["dashcards"]:
            if dashcard["card_id"] is None:
                continue
            card = fake.cards[dashcard["card_id"]]
            tags = card["dataset_query"]["native"]["template-tags"]
            mapped = {m["target"][1][1] for m in dashcard["parameter_mappings"]}
            assert mapped == set(tags)
            assert {m["parameter_id"] for m in dashcard["parameter_mappings"]} <= parameter_ids


def test_setup_archives_unlisted_dashboards_and_questions(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (collection_id,) = fake.collections
    old_dashboard = fake.post("/dashboard", {"name": "Old page", "collection_id": collection_id})
    old_card = fake.post("/card", {"name": "Old question", "collection_id": collection_id})
    run_setup(fake, manifest)
    assert fake.dashboards[old_dashboard["id"]]["archived"] is True
    assert fake.cards[old_card["id"]]["archived"] is True
    listed = [item for item in [*fake.cards.values(), *fake.dashboards.values()] if not item.get("archived")]
    assert len(listed) == len(all_cards(manifest)) + len(manifest["dashboards"])


def test_one_dashboard_page(manifest):
    assert [page["name"] for page in manifest["dashboards"]] == ["Emergency dispatch"]


def test_section_title_tiles_are_headings_with_a_name_only(manifest):
    (page,) = manifest["dashboards"]
    headings = [text["markdown"] for text in page["texts"] if text.get("heading")]
    assert headings == ["Key numbers", "Expected calls", "Weather effects on calls",
                        "Response time", "Busiest times"]
    assert not any(character.isdigit() for heading in headings for character in heading)


def test_title_tiles_become_heading_cards(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    displays = [card["visualization_settings"]["virtual_card"]["display"]
                for card in dashboard["dashcards"] if card["card_id"] is None]
    assert displays.count("heading") == 5


def test_latest_complete_periods_come_from_the_completeness_flag(manifest):
    for _, card in all_cards(manifest):
        sql = card["sql"].lower()
        if relations_read(sql) & {"marts.mart_demand_hourly", "marts.mart_response_time"}:
            assert "is_period_complete" in sql, card["file"]
        assert "current_date" not in sql, card["file"]
        if card["file"] not in OUTLOOK_QUESTIONS:
            assert "now()" not in sql, card["file"]
        assert not any(f"'20{year}" in sql for year in range(10, 40)), f"{card['file']} has a fixed date"


def test_cards_do_not_overlap(manifest):
    (page,) = manifest["dashboards"]
    cells = {}
    for item in [*page["texts"], *page["cards"]]:
        row, col, width, height = item["position"]
        tab = item_tab(page, item)
        assert col + width <= 24
        for r in range(row, row + height):
            for c in range(col, col + width):
                where = (tab, r, c)
                assert where not in cells, f"{item.get('file') or item['markdown'][:30]} overlaps {cells[where]}"
                cells[where] = item.get("file") or item["markdown"][:30]


def test_measure_filter_sits_on_the_response_time_heading_only(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    measure_id = setup_metabase.stable_id("Emergency dispatch", "filter", "response_time_measure")
    with_filter = [card["visualization_settings"]["text"] for card in dashboard["dashcards"]
                   if measure_id in card.get("inline_parameters", [])]
    assert with_filter == ["Response time"]
    connected = sorted(fake.cards[card["card_id"]]["name"] for card in dashboard["dashcards"]
                       if any(m["parameter_id"] == measure_id for m in card["parameter_mappings"]))
    assert connected == sorted([
        "Median response time per month (minutes)",
        "90th percentile (P90) response time per month (minutes)",
        "Slowest areas, latest complete month (median minutes, areas with 30 or more calls)",
        "Areas with too few calls to rank, latest complete month",
    ])


def test_headline_median_is_call_to_arrival_only(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"].startswith("key_numbers/median_response_time")]
    assert card["title"] == "Median call to arrival · last month"
    assert card["display"] == "object"  # month label and number, no trend arrow
    assert list(card["columns"]) == ["month", "median_minutes"]
    assert "to_char(r.period_start, 'FMMonth YYYY')" in card["sql"]
    assert card["column_settings"]["median_minutes"]["suffix"] == " min"
    assert set(question_variables(card["sql"])) == {"department"}


def test_measure_filter_survives_a_second_setup_run(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    measure_id = setup_metabase.stable_id("Emergency dispatch", "filter", "response_time_measure")
    assert measure_id in {p["id"] for p in dashboard["parameters"]}
    heading = next(dc for dc in dashboard["dashcards"] if dc["visualization_settings"].get("text") == "Response time")
    assert heading["inline_parameters"] == [measure_id]


def test_dashboard_cards_keep_their_ids_on_a_second_setup_run(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    first = sorted(dc["id"] for dc in dashboard["dashcards"])
    run_setup(fake, manifest)
    assert sorted(dc["id"] for dc in dashboard["dashcards"]) == first


def test_every_data_card_follows_the_department_filter_except_the_named_ones(manifest):
    (page,) = manifest["dashboards"]
    exempt = set(page["not_filtered_by_department"])
    assert exempt == {"weather_effect/call_type_effects_not_applied.sql",
                      "key_numbers/latest_pipeline_run.sql"}
    for card in page["cards"]:
        if item_tab(page, card) == HEALTH_TAB:
            continue
        uses_department = "department" in question_variables(card["sql"])
        assert uses_department == (card["file"] not in exempt), card["file"]


def test_every_column_has_a_display_name(manifest):
    for _, card in all_cards(manifest):
        columns = card.get("columns") or {}
        assert columns, f"{card['file']} has no column display names"
        for name, title in columns.items():
            assert re.search(rf"\b{name}\b", card["sql"]), f"{card['file']}: {name} is not in the SQL"
            assert title and "_" not in title, f"{card['file']}: {name} -> {title!r}"
        for name in card.get("column_settings", {}):
            assert name in columns, f"{card['file']}: settings for unnamed column {name}"


def test_column_names_become_metabase_column_titles(manifest):
    for _, card in all_cards(manifest):
        settings = setup_metabase.visualization_settings(card)["column_settings"]
        for name, title in card["columns"].items():
            assert settings[f'["name","{name}"]']["column_title"] == title


def test_weekday_table_uses_the_full_width(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"] == "busiest_times/calls_by_hour_of_day_and_weekday.sql"]
    row, col, width, height = card["position"]
    assert (col, width) == (0, 24) and height >= 22  # all 24 hours without scrolling
    weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    assert all(card["column_settings"][d] == {"decimals": 1} for d in weekdays)


def test_weather_chart_colours_rain_and_gusts(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"] == "weather_effect/weather_effects_applied_in_the_outlook.sql"]
    settings = card["visualization_settings"]
    assert settings["graph.dimensions"] == ["applies_to", "weather"]
    assert settings["series_settings"]["Rain"]["color"] == "#378ADD"
    assert settings["series_settings"]["Wind gusts"]["color"] == "#EF9F27"
    assert settings["series_settings"]["No measured effect"]["color"] == "#B8BBC3"
    assert card["title"] == "Weather effect on calls per hour (%)"
    # the "no stable effect" row exists only when the department has no applied effect
    assert "where not exists (select 1 from applied)" in card["sql"]
    assert settings["graph.x_axis.labels_enabled"] is False
    assert card["position"][2] == 24
    assert not [text for text in page["texts"] if text["position"][0] == card["position"][0]]


def test_response_time_charts_start_at_zero(manifest):
    (page,) = manifest["dashboards"]
    for card in page["cards"]:
        if card["file"].startswith("response_time/") and card["display"] == "line":
            assert card["visualization_settings"]["graph.y_axis.unpin_from_zero"] is False
            assert "measure" in card["visualization_settings"]["graph.dimensions"]


def test_latest_run_shows_status_and_end_time_only(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"] == "key_numbers/latest_pipeline_run.sql"]
    assert list(card["columns"]) == ["status", "ended"]


def test_latest_run_card_reads_the_overall_pipeline_status(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"] == "key_numbers/latest_pipeline_run.sql"]
    assert relations_read(card["sql"]) == {"ops.pipeline_status"}


def test_dashboard_has_the_two_tabs_in_order(manifest):
    (page,) = manifest["dashboards"]
    assert page["tabs"] == ["Emergency dispatch", "Pipeline health"]
    for item in [*page["texts"], *page["cards"]]:
        assert item_tab(page, item) in page["tabs"]


def health_cards(page):
    return {card["file"]: card for card in page["cards"] if item_tab(page, card) == HEALTH_TAB}


def test_pipeline_health_tab_has_the_seven_cards_and_the_runs_card(manifest):
    (page,) = manifest["dashboards"]
    assert sorted(health_cards(page)) == sorted(f"pipeline_health/{name}.sql" for name in [
        "pipeline_status", "recent_pipeline_runs", "source_freshness", "rows_per_layer_latest_run",
        "quarantine_rows_latest_run", "dbt_results_latest_run", "forecast_accuracy_by_lead_day",
        "runs_shown_below"])
    assert all(card["file"].startswith("pipeline_health/") == (item_tab(page, card) == HEALTH_TAB)
               for card in page["cards"])


def test_pipeline_health_cards_have_no_filter(manifest):
    (page,) = manifest["dashboards"]
    for card in health_cards(page).values():
        assert question_variables(card["sql"]) == {}, card["file"]
    assert not any(flt.get("on_heading") and item_tab(page, {"markdown": flt["on_heading"]}) == HEALTH_TAB
                   for flt in page["filters"])


def test_pipeline_health_cards_read_only_the_run_tables_and_the_accuracy_kpi(manifest):
    (page,) = manifest["dashboards"]
    for card in health_cards(page).values():
        assert relations_read(card["sql"]) <= HEALTH_READS, card["file"]


def test_recent_runs_show_retries_and_reasons_newest_first(manifest):
    (page,) = manifest["dashboards"]
    card = health_cards(page)["pipeline_health/recent_pipeline_runs.sql"]
    assert relations_read(card["sql"]) == {"ops.pipeline_run_status"}
    assert {"run", "run_type", "status", "retries", "reasons"} <= set(card["columns"])
    assert "order by started_at_utc desc" in card["sql"] and "limit 20" in card["sql"]


def test_source_freshness_is_one_row_per_source(manifest):
    (page,) = manifest["dashboards"]
    card = health_cards(page)["pipeline_health/source_freshness.sql"]
    assert "step = 'load_to_postgres'" in card["sql"] and "source <> 'all'" in card["sql"]
    assert "freshness_status" in card["columns"]


def test_rows_per_layer_and_quarantine_show_the_same_run(manifest):
    (page,) = manifest["dashboards"]
    cards = health_cards(page)
    run_choice = ("from ops.pipeline_run_row_count\n    order by measured_at_utc desc\n    limit 1")
    for name in ("rows_per_layer_latest_run", "quarantine_rows_latest_run"):
        card = cards[f"pipeline_health/{name}.sql"]
        assert run_choice in card["sql"], name
    shown = cards["pipeline_health/runs_shown_below.sql"]
    assert "from ops.pipeline_run_row_count order by measured_at_utc desc limit 1" in shown["sql"]
    assert "where step = 'dbt_build'\n     order by recorded_at_utc desc limit 1" in shown["sql"]
    dbt = cards["pipeline_health/dbt_results_latest_run.sql"]
    assert "where step = 'dbt_build'\n    order by recorded_at_utc desc\n    limit 1" in dbt["sql"]
    quarantine = cards["pipeline_health/quarantine_rows_latest_run.sql"]
    assert "c.layer = 'quarantine'" in quarantine["sql"]
    assert {"source", "rule_code", "rule_description", "row_count"} <= set(quarantine["columns"])


def test_dbt_results_count_every_status_by_node_type(manifest):
    (page,) = manifest["dashboards"]
    card = health_cards(page)["pipeline_health/dbt_results_latest_run.sql"]
    assert relations_read(card["sql"]) == {"ops.dbt_node_result"}
    assert {"node_type", "passed", "warned", "failed", "errored", "skipped"} <= set(card["columns"])
    for status in ("'success', 'pass'", "'warn'", "'fail'", "'error'", "'skipped'"):
        assert status in card["sql"]
    assert "max(a.attempt)" in card["sql"]  # latest attempt of each step


def test_forecast_accuracy_is_the_lead_day_table_with_the_experimental_label(manifest):
    (page,) = manifest["dashboards"]
    card = health_cards(page)["pipeline_health/forecast_accuracy_by_lead_day.sql"]
    assert "breakdown = 'lead day'" in card["sql"]
    assert {"window_status", "adjusted_wape_pct", "baseline_wape_pct_same_days", "adjusted_label"} <= set(card["columns"])
    assert card["columns"]["adjusted_wape_pct"].startswith("Experimental weather-adjusted")


def test_setup_creates_the_tabs_once_and_puts_each_card_on_its_tab(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    first_tabs = list(dashboard["tabs"])
    assert [t["name"] for t in first_tabs] == ["Emergency dispatch", "Pipeline health"]
    assert all(t["id"] > 0 for t in first_tabs)
    run_setup(fake, manifest)
    assert dashboard["tabs"] == first_tabs
    tab_names = {t["id"]: t["name"] for t in first_tabs}
    (page,) = manifest["dashboards"]
    expected = {card["title"]: item_tab(page, card) for card in page["cards"]}
    for dashcard in dashboard["dashcards"]:
        assert dashcard["dashboard_tab_id"] in tab_names
        if dashcard["card_id"] is not None:
            title = fake.cards[dashcard["card_id"]]["name"]
            assert tab_names[dashcard["dashboard_tab_id"]] == expected[title], title
            if expected[title] == HEALTH_TAB:
                assert dashcard["parameter_mappings"] == []


def test_department_filter_is_a_dropdown_of_the_two_departments(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    (department,) = [p for p in dashboard["parameters"] if p["slug"] == "department"]
    assert department["values_source_type"] == "static-list"
    assert department["values_source_config"] == {"values": ["Fire/EMS", "Police"]}
    assert department["values_query_type"] == "list"
    assert department["isMultiSelect"] is False
    assert department["default"] == ["Fire/EMS"]


def test_every_filter_with_values_is_a_dropdown(manifest):
    fake = FakeMetabase()
    run_setup(fake, manifest)
    (dashboard,) = fake.dashboards.values()
    for parameter in dashboard["parameters"]:
        assert parameter["values_query_type"] == "list", parameter["slug"]
        assert len(parameter["values_source_config"]["values"]) >= 2, parameter["slug"]


def test_weekday_table_uses_the_busiest_hour_period_and_measure(manifest):
    (page,) = manifest["dashboards"]
    by_file = {card["file"]: card for card in page["cards"]}
    table = by_file["busiest_times/calls_by_hour_of_day_and_weekday.sql"]
    busiest = by_file["key_numbers/busiest_weekday_and_hour.sql"]
    for card in (table, busiest):
        assert "interval '11 months'" in card["sql"] and "count(distinct date_local)" in card["sql"]
    assert "last 12 months" in table["title"]


class FakeMetabasePermissions:
    """In-memory stand-in for the Metabase user, group and permission endpoints."""

    def __init__(self):
        self.ids = itertools.count(10)
        self.groups = [{"id": 1, "name": "All Users"}, {"id": 2, "name": "Administrators"}]
        self.collection_graph = {"revision": 1, "groups": {"1": {"root": "write", "5": "write", "2": "write"},
                                                           "2": {"root": "write", "5": "write", "2": "write"}}}
        self.data_graph = {"revision": 0, "groups": {
            "1": {"1": {"view-data": "unrestricted", "create-queries": "query-builder-and-native",
                        "download": {"schemas": "full"}}}}}
        self.users, self.memberships, self.passwords = [], {}, {}

    def get(self, path):
        if path == "/permissions/group":
            return list(self.groups)
        if path == "/collection/graph":
            return self.collection_graph
        if path == "/permissions/graph":
            return self.data_graph
        if path == "/database":
            return {"data": [{"id": 1}, {"id": 2}]}
        if path.startswith("/user"):
            return {"data": list(self.users)}
        if path == "/permissions/membership":
            return {str(k): v for k, v in self.memberships.items()}
        raise AssertionError(path)

    def post(self, path, body):
        if path == "/permissions/group":
            group = {"id": next(self.ids), **body}
            self.groups.append(group)
            return group
        if path == "/user":
            user = {"id": next(self.ids), "is_superuser": False, **{k: v for k, v in body.items() if k != "password"}}
            self.passwords[user["id"]] = body["password"]
            self.users.append(user)
            return user
        if path == "/permissions/membership":
            self.memberships.setdefault(body["user_id"], []).append({"group_id": body["group_id"]})
            return {}
        raise AssertionError(path)

    def put(self, path, body):
        if path == "/collection/graph":
            for group, access in body["groups"].items():
                self.collection_graph["groups"].setdefault(group, {}).update(access)
            self.collection_graph["revision"] += 1
            return
        if path == "/permissions/graph":
            for group, access in body["groups"].items():
                self.data_graph["groups"].setdefault(group, {}).update(access)
            self.data_graph["revision"] += 1
            return
        if path.endswith("/password"):
            self.passwords[int(path.split("/")[2])] = body["password"]
            return
        user = next(u for u in self.users if u["id"] == int(path.split("/")[2]))
        user.update(body)


def test_reviewer_can_only_view_the_dashboard_collection():
    fake = FakeMetabasePermissions()
    for _ in range(2):  # a second run changes nothing
        user_id, group = setup_metabase.ensure_reviewer(fake, 5, "secret-password", False)
    (user,) = fake.users
    assert user["email"] == "reviewer@dispatch.local"
    assert (user["first_name"], user["last_name"]) == ("Dashboard", "reviewer")
    assert user["is_superuser"] is False
    assert fake.memberships[user_id] == [{"group_id": group}]
    assert [g["name"] for g in fake.groups].count("Dashboard reviewers") == 1
    collections = fake.collection_graph["groups"]
    assert collections[str(group)] == {"root": "none", "5": "read", "2": "none"}
    assert set(collections["1"].values()) == {"none"}
    assert collections["2"]["5"] == "write"  # administrators keep their access
    for group_key in ("1", str(group)):
        for database in ("1", "2"):
            access = fake.data_graph["groups"][group_key][database]
            assert access["create-queries"] == "no"
            assert access["download"] == {"schemas": "none"}
    assert fake.passwords[user_id] == "secret-password"


def test_reviewer_password_is_generated_once_into_env(tmp_path):
    env_file = tmp_path / ".env"
    env_file.write_text("PG_DATABASE=warehouse")
    password, new = setup_metabase.reviewer_password(env_file, {})
    assert new and len(password) >= 20
    assert env_file.read_text() == f"PG_DATABASE=warehouse\nMETABASE_REVIEWER_PASSWORD={password}\n"
    again, new_again = setup_metabase.reviewer_password(env_file, {"METABASE_REVIEWER_PASSWORD": password})
    assert (again, new_again) == (password, False)


def outlook_cards(page):
    return {card["file"]: card for card in page["cards"] if card["file"] in OUTLOOK_QUESTIONS}


def test_expected_calls_read_the_department_outlook_baseline_only(manifest):
    (page,) = manifest["dashboards"]
    cards = outlook_cards(page)
    assert set(cards) == OUTLOOK_QUESTIONS
    for card in cards.values():
        assert relations_read(card["sql"]) == {"marts.mart_outlook_department_hourly"}, card["file"]
        assert "adjusted" not in card["sql"].lower(), card["file"]
        assert set(question_variables(card["sql"])) == {"department"}, card["file"]


def test_expected_calls_start_today_in_san_francisco(manifest):
    (page,) = manifest["dashboards"]
    for card in outlook_cards(page).values():
        assert f"date_local >= {SF_TODAY}" in card["sql"], card["file"]
        assert "now()" not in card["sql"].replace(SF_TODAY, ""), card["file"]


def test_expected_calls_titles_and_date_range(manifest):
    (page,) = manifest["dashboards"]
    cards = outlook_cards(page)
    key = cards["key_numbers/expected_calls_next_7_days.sql"]
    chart = cards["expected_calls/expected_calls_per_day.sql"]
    dates = cards["expected_calls/outlook_dates.sql"]
    assert key["title"] == "Expected calls" and key["columns"]["date_range"] == "From today"
    assert "next 7 days, from today" in chart["title"]
    assert list(key["columns"]) == ["expected_calls", "date_range"]
    assert {"days_shown", "outlook_days", "data_up_to", "built_on"} == set(dates["columns"])
    for card in (key, dates):
        assert "'no outlook day from today on'" in card["sql"]
    assert chart["display"] == "bar" and chart["visualization_settings"]["graph.dimensions"] == ["day"]
    assert "to_char(date_local, 'Dy Mon FMDD') as day" in chart["sql"] and "order by date_local" in chart["sql"]


def test_no_placeholder_text_left(manifest):
    (page,) = manifest["dashboards"]
    assert not [text["markdown"] for text in page["texts"] if "not built yet" in text["markdown"].lower()]


def test_weather_effect_card_shows_what_the_department_outlook_applies(manifest):
    (page,) = manifest["dashboards"]
    (card,) = [c for c in page["cards"] if c["file"] == "weather_effect/weather_effects_applied_in_the_outlook.sql"]
    assert relations_read(card["sql"]) == {"marts.weather_effect_department_selection", "marts.mart_weather_impact"}
    assert "i.target_level = 'department'" in card["sql"]
    assert "marts.weather_effect_department_selection" in page["reads"]
    assert "marts.weather_effect_selection" not in page["reads"]


def test_key_cards_are_label_and_value_cards_with_short_titles(manifest):
    (page,) = manifest["dashboards"]
    keys = [c for c in page["cards"] if c["file"].startswith("key_numbers/")]
    assert len(keys) == 4
    for card in keys:
        assert card["display"] == "object", card["file"]
        # about 5 characters fit per grid column (31 of a 35-character title showed at width 6)
        assert len(card["title"]) <= 5 * card["position"][2] + 1, card["title"]
    assert sum(card["position"][2] for card in keys) == 24
    busiest = next(c for c in keys if c["file"] == "key_numbers/busiest_weekday_and_hour.sql")
    assert "left(weekday, 3)" in busiest["sql"] and "' calls on average'" not in busiest["sql"]

