"""Read dashboard/dashboards.yml and the question SQL files it names."""

import re
from pathlib import Path

import yaml

DASHBOARD_DIR = Path(__file__).resolve().parent
MANIFEST_PATH = DASHBOARD_DIR / "dashboards.yml"
QUESTIONS_DIR = DASHBOARD_DIR / "questions"

VARIABLE = re.compile(r"\{\{\s*(\w+)\s*\}\}")
OPTIONAL_BLOCK = re.compile(r"\[\[(.*?)\]\]", re.DOTALL)
SCHEMA_RELATION = re.compile(r"\b([a-z_][a-z0-9_]*)\.([a-z_][a-z0-9_]*)\b", re.IGNORECASE)
SQL_COMMENT = re.compile(r"--[^\n]*")
WAREHOUSE_SCHEMAS = {"bronze", "silver", "gold", "quarantine", "marts", "ops", "public"}


def load_manifest(path=MANIFEST_PATH):
    """Return the parsed manifest, with each card's SQL text added under 'sql'."""
    with open(path, encoding="utf-8") as handle:
        manifest = yaml.safe_load(handle)
    for page in manifest["dashboards"]:
        for card in page["cards"]:
            card["sql"] = (QUESTIONS_DIR / card["file"]).read_text(encoding="utf-8")
    return manifest


def item_tab(page, item):
    """The tab a card or text is on: its tab key, or the page's first tab (None without tabs)."""
    tabs = page.get("tabs") or []
    tab = item.get("tab") or (tabs[0] if tabs else None)
    if tab is not None and tab not in tabs:
        raise ValueError(f"{item.get('file') or item.get('markdown', '')[:30]}: tab {tab!r} is not in {tabs}")
    return tab


def question_variables(sql):
    """Return {variable name: required}; a variable is optional when it only appears inside [[ ]]."""
    optional_text = " ".join(OPTIONAL_BLOCK.findall(sql))
    required_text = OPTIONAL_BLOCK.sub(" ", sql)
    variables = {name: False for name in VARIABLE.findall(optional_text)}
    for name in VARIABLE.findall(required_text):
        variables[name] = True
    return variables


def render_with_defaults(sql, filters):
    """Return plain SQL as Metabase runs it with the filter defaults and no optional filter set.

    Optional [[ ]] blocks are removed; each remaining {{name}} is replaced by the default of
    the filter with that name (quoted for text, as is for numbers).
    """
    by_name = {f["name"]: f for f in filters}
    plain = OPTIONAL_BLOCK.sub("", sql)

    def literal(match):
        name = match.group(1)
        flt = by_name.get(name)
        if flt is None or flt.get("default") is None:
            raise ValueError(f"variable {{{{{name}}}}} has no filter default")
        value = flt["default"]
        if flt["type"] == "number":
            return str(int(value))
        return "'" + str(value).replace("'", "''") + "'"

    return VARIABLE.sub(literal, plain)


def relations_read(sql):
    """Return the set of 'schema.relation' names in the SQL that use a warehouse schema."""
    code = SQL_COMMENT.sub(" ", sql)
    return {
        f"{schema.lower()}.{name.lower()}"
        for schema, name in SCHEMA_RELATION.findall(code)
        if schema.lower() in WAREHOUSE_SCHEMAS
    }
