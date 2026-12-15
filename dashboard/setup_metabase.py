"""Set up Metabase from dashboard/dashboards.yml through the Metabase REST API.

Steps, each safe to run again:
  1. Create the admin user on a fresh Metabase (skipped when an admin exists), then log in.
  2. Add the warehouse connection as the read-only role dashboard_reader, limited to the
     marts and ops schemas, or update it when it exists (matched by name).
  3. Create the collection, then each question as a native SQL card and each page as a
     dashboard; existing cards and dashboards with the same name in the collection are
     updated, not duplicated. A dashboard's tabs, cards and texts are replaced on every run;
     tabs and cards that already exist keep their ids.
  4. Archive the dashboards and questions in the collection that dashboards.yml no longer
     lists. Archived items go to the Metabase trash and can be restored; nothing is deleted.
  5. Create or update the view-only reviewer: a user who is not an admin, in a group that can
     only view the dashboard collection. Every user is also in "All Users", so that group
     loses query writing, downloads and collection access; the reviewer group gets view
     access to the dashboard collection only. Saved questions in a collection someone can
     view still show their results. The reviewer password comes from
     METABASE_REVIEWER_PASSWORD in .env; when it is missing a random one is generated and
     written there.

Settings come from .env: METABASE_ADMIN_EMAIL, METABASE_ADMIN_PASSWORD,
DASHBOARD_READER_PASSWORD, PG_DATABASE, METABASE_REVIEWER_PASSWORD (generated when missing). Metabase is reached at METABASE_URL
(default http://127.0.0.1:3001); it reaches the warehouse at postgres:5432 on the
Compose network.

Usage, from the repo root:
    python -m dashboard.setup_metabase
"""

import secrets
import sys
import uuid
from pathlib import Path

import requests
from dotenv import dotenv_values

from dashboard.manifest import item_tab, load_manifest, question_variables

REPO_DIR = Path(__file__).resolve().parent.parent
DEFAULT_METABASE_URL = "http://127.0.0.1:3001"
READER_ROLE = "dashboard_reader"
REVIEWER_EMAIL = "reviewer@dispatch.local"
REVIEWER_FIRST_NAME = "Dashboard"
REVIEWER_LAST_NAME = "reviewer"
REVIEWER_GROUP = "Dashboard reviewers"
ALL_USERS_GROUP = "All Users"
REVIEWER_PASSWORD_KEY = "METABASE_REVIEWER_PASSWORD"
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


def visualization_settings(card):
    """The card's chart settings, with a display name (and any other column setting) for
    each column under column_settings, keyed the way Metabase keys native query columns."""
    settings = dict(card.get("visualization_settings", {}))
    column_settings = {}
    for name, title in card.get("columns", {}).items():
        column_settings[f'["name","{name}"]'] = {"column_title": title}
    for name, extra in card.get("column_settings", {}).items():
        column_settings.setdefault(f'["name","{name}"]', {}).update(extra)
    if column_settings:
        settings["column_settings"] = column_settings
    return settings


def card_body(page, card, database_id, collection_id):
    return {
        "name": card["title"],
        "description": card.get("description"),
        "display": card["display"],
        "visualization_settings": visualization_settings(card),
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
            parameter["required"] = True
        if "values" in flt or "values_sql" in flt:
            parameter["isMultiSelect"] = False
        values = filter_values(client, database_id, flt)
        if values is not None:
            # values_query_type "list" makes the filter a dropdown of these values; without it
            # Metabase shows the filter with no choice of values.
            parameter["values_source_type"] = "static-list"
            parameter["values_source_config"] = {"values": values}
            parameter["values_query_type"] = "list"
        parameters.append(parameter)
    return parameters


def dashcard_key(dashcard):
    """What a dashboard card shows: its question, or the text of a text or heading card."""
    if dashcard.get("card_id") is not None:
        return ("question", dashcard["card_id"])
    return ("text", dashcard["visualization_settings"].get("text"))


def dashboard_tabs(page, existing_tabs=None):
    """The page's tabs as Metabase takes them: [{id, name}], in manifest order. A tab that
    already exists (by name) keeps its id; a new tab gets a negative id, which the dashboard
    cards use to point at it in the same request. Empty when the page has no tabs."""
    existing_tabs = existing_tabs or {}
    return [{"id": existing_tabs.get(name, -(position + 1)), "name": name}
            for position, name in enumerate(page.get("tabs") or [])]


def dashcards(page, card_ids, existing_ids=None, tab_ids=None):
    """The dashboard cards of the page. A card that is already on the dashboard keeps its id,
    so Metabase updates it instead of deleting and adding it again (deleting a heading card
    also deletes the filter placed on it). New cards get negative ids. tab_ids maps tab name
    to the id from dashboard_tabs; each card gets the id of its tab."""
    existing_ids = existing_ids or {}
    tab_ids = tab_ids or {}
    cards = []
    next_id = -1
    for text in page.get("texts", []):
        row, col, width, height = text["position"]
        display = "heading" if text.get("heading") else "text"
        on_this_heading = [
            stable_id(page["name"], "filter", flt["name"])
            for flt in page["filters"]
            if text.get("heading") and flt.get("on_heading") == text["markdown"]
        ]
        dashcard_id = existing_ids.get(("text", text["markdown"]))
        if dashcard_id is None:
            dashcard_id, next_id = next_id, next_id - 1
        cards.append({
            "id": dashcard_id, "card_id": None, "row": row, "col": col, "size_x": width, "size_y": height,
            "dashboard_tab_id": tab_ids.get(item_tab(page, text)),
            "parameter_mappings": [], "inline_parameters": on_this_heading,
            "visualization_settings": {
                "virtual_card": {"name": None, "display": display, "visualization_settings": {},
                                 "dataset_query": {}, "archived": False},
                "text": text["markdown"],
            },
        })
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
        dashcard_id = existing_ids.get(("question", card_id))
        if dashcard_id is None:
            dashcard_id, next_id = next_id, next_id - 1
        cards.append({
            "id": dashcard_id, "card_id": card_id, "row": row, "col": col, "size_x": width, "size_y": height,
            "dashboard_tab_id": tab_ids.get(item_tab(page, card)),
            "parameter_mappings": mappings, "visualization_settings": {},
        })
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
        existing_ids, existing_tabs = {}, {}
        if page["name"] in existing_dashboards:
            dashboard_id = existing_dashboards[page["name"]]
            current = client.get(f"/dashboard/{dashboard_id}")
            for dashcard in current.get("dashcards", []):
                existing_ids.setdefault(dashcard_key(dashcard), dashcard["id"])
            existing_tabs = {tab["name"]: tab["id"] for tab in current.get("tabs") or []}
        else:
            dashboard_id = client.post(
                "/dashboard",
                {"name": page["name"], "description": page.get("description"),
                 "collection_id": collection_id, "parameters": parameters},
            )["id"]
            existing_dashboards[page["name"]] = dashboard_id
        tabs = dashboard_tabs(page, existing_tabs)
        body = {"name": page["name"], "description": page.get("description"), "parameters": parameters,
                "dashcards": dashcards(page, card_ids, existing_ids, {t["name"]: t["id"] for t in tabs})}
        if tabs:
            body["tabs"] = tabs
        client.put(f"/dashboard/{dashboard_id}", body)
        print(f"dashboard '{page['name']}': {len(page['cards'])} questions on "
              f"{len(tabs) or 1} tab(s), id {dashboard_id}")


def archive_unlisted(client, manifest, collection_id):
    """Archive the collection's dashboards and questions that the manifest does not list."""
    listed = {
        "dashboard": {page["name"] for page in manifest["dashboards"]},
        "card": {card["title"] for page in manifest["dashboards"] for card in page["cards"]},
    }
    archived = []
    for model in ("dashboard", "card"):
        for name, item_id in collection_items(client, collection_id, model).items():
            if name not in listed[model]:
                client.put(f"/{model}/{item_id}", {"archived": True})
                archived.append((model, name))
                print(f"archived {'dashboard' if model == 'dashboard' else 'question'} '{name}', id {item_id}")
    return archived


def reviewer_password(env_path, env):
    """The reviewer password from .env; when missing, a random one is generated and appended
    to .env. Returns (password, newly generated)."""
    if env.get(REVIEWER_PASSWORD_KEY):
        return env[REVIEWER_PASSWORD_KEY], False
    password = secrets.token_urlsafe(18)
    text = Path(env_path).read_text(encoding="utf-8") if Path(env_path).exists() else ""
    separator = "" if not text or text.endswith("\n") else "\n"
    with open(env_path, "a", encoding="utf-8") as handle:
        handle.write(f"{separator}{REVIEWER_PASSWORD_KEY}={password}\n")
    return password, True


def group_id(client, name, create=False):
    for group in client.get("/permissions/group"):
        if group["name"] == name:
            return group["id"]
    if not create:
        raise RuntimeError(f"group '{name}' not found")
    return client.post("/permissions/group", {"name": name})["id"]


def ensure_reviewer(client, collection_id, password, password_is_new):
    """Create or update the view-only reviewer, its group and the permissions."""
    reviewer_group = group_id(client, REVIEWER_GROUP, create=True)
    all_users = group_id(client, ALL_USERS_GROUP)

    # Collections: All Users sees none; the reviewer group may only view the dashboard collection.
    graph = client.get("/collection/graph")
    collections = set()
    for access in graph["groups"].values():
        collections |= set(access)
    collections |= {"root", str(collection_id)}
    changes = {
        str(all_users): {key: "none" for key in collections},
        str(reviewer_group): {key: ("read" if key == str(collection_id) else "none") for key in collections},
    }
    client.put("/collection/graph", {"revision": graph["revision"], "groups": changes})

    # Data: no query writing and no downloads, for both groups on every database. Viewing a
    # saved question in a viewable collection still shows its results.
    graph = client.get("/permissions/graph")
    databases = [database["id"] for database in as_list(client.get("/database"))]
    no_queries = {"view-data": "unrestricted", "create-queries": "no", "download": {"schemas": "none"}}
    changes = {str(group): {str(database): dict(no_queries) for database in databases}
               for group in (all_users, reviewer_group)}
    client.put("/permissions/graph", {"revision": graph["revision"], "groups": changes})

    users = as_list(client.get("/user?status=all"))
    user = next((u for u in users if u["email"].lower() == REVIEWER_EMAIL), None)
    if user is None:
        user = client.post("/user", {"first_name": REVIEWER_FIRST_NAME, "last_name": REVIEWER_LAST_NAME,
                                     "email": REVIEWER_EMAIL, "password": password})
        print(f"created the reviewer user {REVIEWER_EMAIL}")
    else:
        client.put(f"/user/{user['id']}", {"first_name": REVIEWER_FIRST_NAME, "last_name": REVIEWER_LAST_NAME,
                                           "is_superuser": False, "is_active": True})
        if password_is_new:
            client.put(f"/user/{user['id']}/password", {"password": password})
        print(f"updated the reviewer user {REVIEWER_EMAIL}")
    memberships = client.get("/permissions/membership").get(str(user["id"]), [])
    if not any(m["group_id"] == reviewer_group for m in memberships):
        client.post("/permissions/membership", {"group_id": reviewer_group, "user_id": user["id"]})
    print(f"reviewer group '{REVIEWER_GROUP}': view only, collection id {collection_id}")
    return user["id"], reviewer_group


def main():
    env_path = REPO_DIR / ".env"
    env = dotenv_values(env_path)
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
    archive_unlisted(client, manifest, collection_id)
    password, password_is_new = reviewer_password(env_path, env)
    if password_is_new:
        print(f"generated a reviewer password and stored it in .env as {REVIEWER_PASSWORD_KEY}")
    ensure_reviewer(client, collection_id, password, password_is_new)
    return 0


if __name__ == "__main__":
    sys.exit(main())
