"""Tests for the dashboard manifest, the question SQL files and the Metabase setup script."""

import itertools

import pytest

from dashboard import setup_metabase
from dashboard.manifest import (
    QUESTIONS_DIR,
    load_manifest,
    question_variables,
    relations_read,
    render_with_defaults,
)

ALLOWED_SCHEMAS = {"marts", "ops"}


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
            return {"data": [item for item in store.values() if item["collection_id"] == collection_id]}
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
        store[int(item_id)].update(body)


def run_setup(fake, manifest):
    database_id = setup_metabase.ensure_database(fake, manifest["database_name"], "warehouse", "secret")
    collection_id = setup_metabase.ensure_collection(fake, manifest["collection"])
    setup_metabase.ensure_dashboards(fake, manifest, database_id, collection_id)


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


def test_demand_history_years_default_to_last_complete_year_in_sql(manifest):
    (page,) = [p for p in manifest["dashboards"] if p["name"] == "Demand history"]
    year_filters = [f for f in page["filters"] if f["name"] in ("from_year", "to_year")]
    assert len(year_filters) == 2 and all(f.get("default") is None for f in year_filters)
    for card in page["cards"]:
        variables = question_variables(card["sql"])
        if "from_year" in variables:
            assert variables["from_year"] is False and variables["to_year"] is False
            assert "last_complete" in render_with_defaults(card["sql"], page["filters"])


def test_weather_years_fixed_to_the_measured_period(manifest):
    (page,) = [p for p in manifest["dashboards"] if p["name"] == "Weather impact"]
    defaults = {f["name"]: f.get("default") for f in page["filters"]}
    assert (defaults["from_year"], defaults["to_year"]) == (2024, 2025)
    assert any("2024-2025 by default" in t["markdown"] for t in page["texts"])
