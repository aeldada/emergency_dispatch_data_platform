"""Read-only checks of the Metabase dashboards through the Metabase REST API.

Subcommands:
  summary  lists the collection's dashboards and questions with their ids
  cards    runs every question through Metabase with its default filters; prints row counts
  compare  runs two questions through Metabase with set filters and compares the numbers
           with a direct query on the mart, run as dashboard_reader

Nothing in Metabase or the warehouse is changed. Settings come from .env as for
setup_metabase.py; compare also uses PG_HOST, PG_PORT, PG_DATABASE.
Exits with 1 when a question fails, returns no rows, or a comparison differs.

Usage, from the repo root:
    python -m dashboard.verify_metabase summary
    python -m dashboard.verify_metabase cards
    python -m dashboard.verify_metabase compare
"""

import sys
from decimal import Decimal
from pathlib import Path

import psycopg
from dotenv import dotenv_values

from dashboard.manifest import load_manifest
from dashboard.setup_metabase import DEFAULT_METABASE_URL, READER_ROLE, MetabaseClient, as_list

REPO_DIR = Path(__file__).resolve().parent.parent


def connect(env):
    client = MetabaseClient(env.get("METABASE_URL") or DEFAULT_METABASE_URL)
    client.session_id = client.post(
        "/session", {"username": env["METABASE_ADMIN_EMAIL"], "password": env["METABASE_ADMIN_PASSWORD"]}
    )["id"]
    return client


def collection_content(client, collection_name):
    """Return ({dashboard name: id}, {question name: id}) of the named top-level collection."""
    for collection in as_list(client.get("/collection")):
        if collection.get("name") == collection_name and not collection.get("archived"):
            items = as_list(client.get(f"/collection/{collection['id']}/items"))
            dashboards = {i["name"]: i["id"] for i in items if i["model"] == "dashboard"}
            cards = {i["name"]: i["id"] for i in items if i["model"] == "card"}
            return dashboards, cards
    raise RuntimeError(f"collection '{collection_name}' not found")


def run_card(client, card_id, filters=None):
    """Run a question through Metabase; filters maps variable name to value."""
    parameters = [
        {
            "type": "number/=" if isinstance(value, int) else "category",
            "target": ["variable", ["template-tag", name]],
            "value": value,
        }
        for name, value in (filters or {}).items()
    ]
    result = client.post(f"/card/{card_id}/query", {"parameters": parameters})
    if result.get("status") not in (None, "completed") or result.get("error"):
        raise RuntimeError(result.get("error") or result.get("status"))
    columns = [col["name"] for col in result["data"]["cols"]]
    return [dict(zip(columns, row)) for row in result["data"]["rows"]]


def summary(client, manifest):
    dashboards, cards = collection_content(client, manifest["collection"])
    for name, item_id in sorted(dashboards.items()):
        print(f"dashboard {item_id:4}  {name}")
    for name, item_id in sorted(cards.items()):
        print(f"question  {item_id:4}  {name}")
    print(f"{len(dashboards)} dashboards, {len(cards)} questions")
    return 0


def cards(client, manifest):
    _, card_ids = collection_content(client, manifest["collection"])
    failures = 0
    for page in manifest["dashboards"]:
        for card in page["cards"]:
            try:
                rows = run_card(client, card_ids[card["title"]])
                status = "ok" if rows else "NO ROWS"
                failures += 0 if rows else 1
                print(f"{status:8} {len(rows):6} rows  {page['name']} / {card['title']}")
            except (RuntimeError, KeyError) as error:
                failures += 1
                print(f"{'ERROR':8} {page['name']} / {card['title']}: {error}")
    print(f"{failures} question(s) failed or returned no rows")
    return 1 if failures else 0


def compare(client, manifest, env):
    _, card_ids = collection_content(client, manifest["collection"])
    failures = 0
    with psycopg.connect(
        host=env["PG_HOST"], port=env["PG_PORT"], dbname=env["PG_DATABASE"],
        user=READER_ROLE, password=env["DASHBOARD_READER_PASSWORD"],
    ) as conn:
        # Response time: Fire/EMS, EMS, Citywide, latest complete month
        rows = run_card(client, card_ids["Latest complete month by area"],
                        {"department": "Fire/EMS", "service": "EMS", "priority": "All"})
        shown = next(r for r in rows if r["area"] == "Citywide")
        direct = conn.execute(
            """
            select period_start, round(c2a_median_s / 60.0, 1), round(c2a_p90_s / 60.0, 1), c2a_n_used
            from marts.mart_response_time
            where level = 'month_citywide_service' and department = 'Fire/EMS' and service = 'EMS'
              and period_start = (select max(period_start) from marts.mart_response_time
                                  where department = 'Fire/EMS' and period_type = 'month'
                                    and is_period_complete)
            """
        ).fetchone()
        shown_values = (str(shown["month"])[:10], Decimal(str(shown["call_to_arrival_median_minutes"])),
                        Decimal(str(shown["call_to_arrival_p90_minutes"])), shown["call_to_arrival_calls_used"])
        direct_values = (str(direct[0]), direct[1], direct[2], direct[3])
        same = shown_values == direct_values
        failures += 0 if same else 1
        print(f"{'PASS' if same else 'FAIL'}  Response time, Fire/EMS EMS Citywide latest month "
              f"(month, median min, p90 min, calls used): Metabase {shown_values} / mart {direct_values}")

        # Demand history: Police, Citywide, calls in 2025 over all services
        rows = run_card(client, card_ids["Calls per year (all years)"],
                        {"department": "Police", "area": "Citywide"})
        shown_total = sum(r["calls"] for r in rows if int(r["year"]) == 2025)
        direct_total = conn.execute(
            "select sum(demand_calls) from marts.mart_demand_hourly where department = 'Police' and year = 2025"
        ).fetchone()[0]
        same = shown_total == direct_total
        failures += 0 if same else 1
        print(f"{'PASS' if same else 'FAIL'}  Demand history, Police Citywide 2025 calls: "
              f"Metabase {shown_total} / mart {direct_total}")
    return 1 if failures else 0


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("summary", "cards", "compare"):
        print(__doc__, file=sys.stderr)
        return 2
    env = dotenv_values(REPO_DIR / ".env")
    manifest = load_manifest()
    client = connect(env)
    if sys.argv[1] == "summary":
        return summary(client, manifest)
    if sys.argv[1] == "cards":
        return cards(client, manifest)
    return compare(client, manifest, env)


if __name__ == "__main__":
    sys.exit(main())
