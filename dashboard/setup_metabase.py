"""Set up Metabase from dashboard/dashboards.yml through the Metabase REST API.

Steps, each safe to run again:
  1. Create the admin user on a fresh Metabase (skipped when an admin exists), then log in.
  2. Add the warehouse connection as the read-only role dashboard_reader, limited to the
     marts and ops schemas, or update it when it exists (matched by name).
  3. Create the collection, then each question as a native SQL card and each page as a
     dashboard; existing cards and dashboards with the same name in the collection are
     updated, not duplicated. A dashboard's cards and texts are replaced on every run.

Settings come from .env: METABASE_ADMIN_EMAIL, METABASE_ADMIN_PASSWORD,
DASHBOARD_READER_PASSWORD, PG_DATABASE. Metabase is reached at METABASE_URL
(default http://127.0.0.1:3001); it reaches the warehouse at postgres:5432 on the
Compose network.

Usage, from the repo root:
    python -m dashboard.setup_metabase
"""

import sys
import uuid
from pathlib import Path

import requests
from dotenv import dotenv_values

from dashboard.manifest import load_manifest, question_variables

REPO_DIR = Path(__file__).resolve().parent.parent
DEFAULT_METABASE_URL = "http://127.0.0.1:3001"
READER_ROLE = "dashboard_reader"
WAREHOUSE_HOST = "postgres"
WAREHOUSE_PORT = 5432
ID_NAMESPACE = uuid.UUID("6f1c1f1e-3c55-4c1b-9d3e-5d1a2f0b7a10")


class MetabaseClient:
    """Small wrapper around the Metabase REST API with a session token."""

    def __init__(self, base_url, http=None):
        self.base_url = base_url.rstrip("/")
        self.http = http or requests.Session()
        self.session_id = None

    def request(self, method, path, json=None):
        headers = {"X-Metabase-Session": self.session_id} if self.session_id else {}
        response = self.http.request(
            method, f"{self.base_url}/api{path}", json=json, headers=headers, timeout=120
        )
        if response.status_code >= 400:
            raise RuntimeError(f"{method} /api{path} failed: {response.status_code} {response.text[:500]}")
        return response.json() if response.content else None

    def get(self, path):
        return self.request("GET", path)

    def post(self, path, body):
        return self.request("POST", path, body)

    def put(self, path, body):
        return self.request("PUT", path, body)


def as_list(result):
    """Metabase list endpoints return either a list or {'data': [...]}."""
    return result["data"] if isinstance(result, dict) and "data" in result else result


def stable_id(*parts):
    """Same id for the same names on every run."""
    return str(uuid.uuid5(ID_NAMESPACE, "/".join(parts)))


def log_in(client, email, password):
    properties = client.get("/session/properties")
    setup_token = properties.get("setup-token")
    if setup_token and not properties.get("has-user-setup"):
        result = client.post(
            "/setup",
            {
                "token": setup_token,
                "user": {
                    "email": email,
                    "password": password,
                    "first_name": "Dashboard",
                    "last_name": "Admin",
                    "site_name": "Emergency dispatch",
                },
                "prefs": {"site_name": "Emergency dispatch", "site_locale": "en", "allow_tracking": False},
            },
        )
        client.session_id = result["id"]
        print("created the admin user")
        return
    client.session_id = client.post("/session", {"username": email, "password": password})["id"]


def ensure_database(client, name, dbname, reader_password):
    details = {
        "host": WAREHOUSE_HOST,
        "port": WAREHOUSE_PORT,
        "dbname": dbname,
        "user": READER_ROLE,
        "password": reader_password,
        "ssl": False,
        "schema-filters-type": "inclusion",
        "schema-filters-patterns": "marts,ops",
    }
    for database in as_list(client.get("/database")):
        if database["name"] == name:
            client.put(f"/database/{database['id']}", {"name": name, "engine": "postgres", "details": details})
            print(f"updated database connection '{name}'")
            return database["id"]
    created = client.post("/database", {"name": name, "engine": "postgres", "details": details})
    print(f"added database connection '{name}'")
    return created["id"]


def ensure_collection(client, name):
    for collection in as_list(client.get("/collection")):
        if collection.get("name") == name and not collection.get("archived") and collection.get("location", "/") == "/":
            return collection["id"]
    return client.post("/collection", {"name": name, "parent_id": None})["id"]


def collection_items(client, collection_id, model):
    items = as_list(client.get(f"/collection/{collection_id}/items?models={model}"))
    return {item["name"]: item["id"] for item in items}


def filter_values(client, database_id, flt):
    """Fixed values of a filter, or the first column of its values_sql run once now."""
    if "values" in flt:
        return [str(value) for value in flt["values"]]
    if "values_sql" not in flt:
        return None
    result = client.post(
        "/dataset", {"database": database_id, "type": "native", "native": {"query": flt["values_sql"]}}
    )
    return [str(row[0]) for row in result["data"]["rows"]]


def template_tags(page, card):
    """Template tag definitions for the variables in the card's SQL."""
    filters = {f["name"]: f for f in page["filters"]}
    tags = {}
    for name, required in question_variables(card["sql"]).items():
        flt = filters.get(name)
        if flt is None:
            raise ValueError(f"{card['file']}: variable {{{{{name}}}}} has no filter on page {page['name']}")
        tag = {
            "id": stable_id(page["name"], card["file"], name),
            "name": name,
            "display-name": flt["label"],
            "type": "number" if flt["type"] == "number" else "text",
            "required": required,
        }
        if flt.get("default") is not None:
            tag["default"] = str(flt["default"])
        tags[name] = tag
    return tags


def card_body(page, card, database_id, collection_id):
    return {
        "name": card["title"],
        "description": card.get("description"),
        "display": card["display"],
        "visualization_settings": card.get("visualization_settings", {}),
        "collection_id": collection_id,
        "dataset_query": {
            "type": "native",
            "database": database_id,
            "native": {"query": card["sql"], "template-tags": template_tags(page, card)},
        },
    }


def dashboard_parameters(client, database_id, page):
    parameters = []
    for flt in page["filters"]:
        number = flt["type"] == "number"
        parameter = {
            "id": stable_id(page["name"], "filter", flt["name"]),
            "name": flt["label"],
            "slug": flt["name"],
            "type": "number/=" if number else "string/=",
            "sectionId": "number" if number else "string",
        }
        if flt.get("default") is not None:
            parameter["default"] = [flt["default"] if number else str(flt["default"])]
        values = filter_values(client, database_id, flt)
        if values is not None:
            parameter["values_source_type"] = "static-list"
            parameter["values_source_config"] = {"values": values}
        parameters.append(parameter)
    return parameters


def dashcards(page, card_ids):
    cards = []
    next_id = -1
    for text in page.get("texts", []):
        row, col, width, height = text["position"]
        cards.append({
            "id": next_id, "card_id": None, "row": row, "col": col, "size_x": width, "size_y": height,
            "parameter_mappings": [],
            "visualization_settings": {
                "virtual_card": {"name": None, "display": "text", "visualization_settings": {},
                                 "dataset_query": {}, "archived": False},
                "text": text["markdown"],
            },
        })
        next_id -= 1
    for card in page["cards"]:
        row, col, width, height = card["position"]
        card_id = card_ids[card["file"]]
        mappings = [
            {
                "parameter_id": stable_id(page["name"], "filter", name),
                "card_id": card_id,
                "target": ["variable", ["template-tag", name]],
            }
            for name in question_variables(card["sql"])
        ]
        cards.append({
            "id": next_id, "card_id": card_id, "row": row, "col": col, "size_x": width, "size_y": height,
            "parameter_mappings": mappings, "visualization_settings": {},
        })
        next_id -= 1
    return cards


def ensure_dashboards(client, manifest, database_id, collection_id):
    existing_cards = collection_items(client, collection_id, "card")
    existing_dashboards = collection_items(client, collection_id, "dashboard")
    for page in manifest["dashboards"]:
        card_ids = {}
        for card in page["cards"]:
            body = card_body(page, card, database_id, collection_id)
            if card["title"] in existing_cards:
                card_id = existing_cards[card["title"]]
                client.put(f"/card/{card_id}", body)
            else:
                card_id = client.post("/card", body)["id"]
                existing_cards[card["title"]] = card_id
            card_ids[card["file"]] = card_id

        parameters = dashboard_parameters(client, database_id, page)
        if page["name"] in existing_dashboards:
            dashboard_id = existing_dashboards[page["name"]]
        else:
            dashboard_id = client.post(
                "/dashboard",
                {"name": page["name"], "description": page.get("description"),
                 "collection_id": collection_id, "parameters": parameters},
            )["id"]
            existing_dashboards[page["name"]] = dashboard_id
        client.put(
            f"/dashboard/{dashboard_id}",
            {"name": page["name"], "description": page.get("description"), "parameters": parameters,
             "dashcards": dashcards(page, card_ids)},
        )
        print(f"dashboard '{page['name']}': {len(page['cards'])} questions, id {dashboard_id}")


def main():
    env = dotenv_values(REPO_DIR / ".env")
    required = ["METABASE_ADMIN_EMAIL", "METABASE_ADMIN_PASSWORD", "DASHBOARD_READER_PASSWORD", "PG_DATABASE"]
    missing = [key for key in required if not env.get(key)]
    if missing:
        print(f"missing in .env: {', '.join(missing)}", file=sys.stderr)
        return 2

    manifest = load_manifest()
    client = MetabaseClient(env.get("METABASE_URL") or DEFAULT_METABASE_URL)
    log_in(client, env["METABASE_ADMIN_EMAIL"], env["METABASE_ADMIN_PASSWORD"])
    database_id = ensure_database(
        client, manifest["database_name"], env["PG_DATABASE"], env["DASHBOARD_READER_PASSWORD"]
    )
    collection_id = ensure_collection(client, manifest["collection"])
    ensure_dashboards(client, manifest, database_id, collection_id)
    return 0


if __name__ == "__main__":
    sys.exit(main())
