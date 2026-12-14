"""Dev/prod isolation of the dbt project, checked from the parsed manifests.

Runs `dbt parse` once per target (dev, prod) with dummy PG_* values: dbt parse does not
connect to the database, so no credentials are needed and nothing is written outside a
temporary folder. Skipped when dbt is not installed.

The live proof (snapshot, dev build, snapshot, compare) is the read-only script
tests/integration/dev_isolation/check_dev_build_leaves_prod_unchanged.py.
"""

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest
import yaml

REPO_ROOT = Path(__file__).resolve().parents[1]
DBT_DIR = REPO_ROOT / "dbt"
PROJECT = "emergency_dispatch"
DUMMY_DATABASE = "isolation_test_db"

PROD_SCHEMAS = {"silver", "gold", "marts", "quarantine", "ops"}
DEV_SCHEMAS = {f"dev_{s}" for s in PROD_SCHEMAS}
SOURCE_SCHEMAS = {"bronze", "ops"}
# The only model hook allowed, by node id: police_call_incremental deletes the calls it
# rebuilds in a pre-hook (see the model's header).
POLICE_INCREMENTAL = "model.emergency_dispatch.police_call_incremental"
ALLOWED_PRE_HOOKS = {POLICE_INCREMENTAL}
# The reviewed text of that pre-hook. The hook in the manifest must equal it apart from
# whitespace outside SQL string literals and Jinja blocks (hook_matches_reviewed).
REVIEWED_POLICE_INCREMENTAL_PRE_HOOK = """
        {% if is_incremental() %}
        create temporary table police_call_incremental__affected_keys on commit drop as
        with new_rows as (
            select record->>'cad_number' as cad_number, source_file
            from {{ source('bronze', 'police_raw') }}
            where loaded_at > (
                    select coalesce(max(bronze_loaded_at), '-infinity'::timestamptz)
                    from {{ this }}
                  ) - interval '{{ var('police_incremental_lookback_hours', 24) }} hours'
        )
        select cad_number from new_rows
        union
        select t.cad_number
        from {{ this }} t
        where t.source_file in (select source_file from new_rows);

        delete from {{ this }}
        where cad_number in (select cad_number from pg_temp.police_call_incremental__affected_keys);
        {% endif %}
"""
# Jinja blocks, and SQL string literals that may contain Jinja blocks, are kept verbatim.
VERBATIM = re.compile(r"\{\{.*?\}\}|\{%.*?%\}|'(?:[^'{]|\{\{.*?\}\}|\{(?!\{)|'')*'", re.DOTALL)
TEMP_TABLE = "police_call_incremental__affected_keys"
ALLOWED_JINJA = re.compile(r"^\{\{ (this|source\('bronze', '\w+'\)|var\('\w+', \d+\)) \}\}$")
WRITE_VERBS = re.compile(r"\b(insert|update|delete|truncate|drop|alter|create|merge|copy|grant|revoke|set|reset|"
                         r"do|execute|call|vacuum|lock|comment|refresh|cluster|reindex)\b", re.IGNORECASE)
WRITING_TYPES = ("model", "seed", "snapshot")


def dbt_executable():
    local = Path(sys.executable).with_name("dbt")
    return str(local) if local.exists() else shutil.which("dbt")


def parse_manifest(target, tmp_path_factory, project_dir=DBT_DIR):
    dbt = dbt_executable()
    if dbt is None:
        pytest.skip("dbt is not installed")
    out = tmp_path_factory.mktemp(f"parse_{target}")
    env = {k: v for k, v in os.environ.items() if not k.startswith(("PG_", "DBT_"))}
    env.update(PG_HOST="localhost", PG_PORT="5432", PG_USER="isolation_test",
               PG_PASSWORD="unused", PG_DATABASE=DUMMY_DATABASE,
               DBT_SEND_ANONYMOUS_USAGE_STATS="false")
    result = subprocess.run(
        [dbt, "parse", "--project-dir", str(project_dir), "--profiles-dir", str(project_dir),
         "--target", target, "--target-path", str(out / "target"), "--log-path", str(out / "logs"),
         "--no-partial-parse"],
        env=env, capture_output=True, text=True, timeout=300)
    assert result.returncode == 0, result.stdout[-2000:] + result.stderr[-2000:]
    return json.loads((out / "target" / "manifest.json").read_text())


@pytest.fixture(scope="module")
def manifests(tmp_path_factory):
    return {t: parse_manifest(t, tmp_path_factory) for t in ("dev", "prod")}


def writing_nodes(manifest):
    return {k: v for k, v in manifest["nodes"].items() if v["resource_type"] in WRITING_TYPES}


def test_dev_target_writes_only_dev_schemas(manifests):
    schemas = {v["schema"] for v in writing_nodes(manifests["dev"]).values()}
    assert schemas == DEV_SCHEMAS


def test_prod_target_writes_only_prod_schemas(manifests):
    schemas = {v["schema"] for v in writing_nodes(manifests["prod"]).values()}
    assert schemas == PROD_SCHEMAS
    assert not any(s.startswith("dev_") for s in schemas)


def test_each_dev_schema_is_dev_prefix_of_prod_schema(manifests):
    dev, prod = manifests["dev"]["nodes"], manifests["prod"]["nodes"]
    assert set(dev) == set(prod)
    wrong = {k: (dev[k]["schema"], prod[k]["schema"]) for k in writing_nodes(manifests["dev"])
             if dev[k]["schema"] != "dev_" + prod[k]["schema"]}
    assert not wrong


def test_sources_read_only_bronze_and_ops(manifests):
    for target in ("dev", "prod"):
        assert {v["schema"] for v in manifests[target]["sources"].values()} == SOURCE_SCHEMAS
    dev_sources = {k: v["schema"] for k, v in manifests["dev"]["sources"].items()}
    prod_sources = {k: v["schema"] for k, v in manifests["prod"]["sources"].items()}
    assert dev_sources == prod_sources


def test_no_run_hooks_or_model_hooks(manifests):
    project = yaml.safe_load((DBT_DIR / "dbt_project.yml").read_text())
    for key in ("on-run-start", "on-run-end", "on_run_start", "on_run_end"):
        assert not project.get(key), key
    for target, manifest in manifests.items():
        assert not [k for k in manifest["nodes"] if k.startswith("operation.")], target
        post_hooked = [k for k, v in manifest["nodes"].items() if v["config"].get("post-hook")]
        assert not post_hooked, (target, post_hooked)
        pre_hooked = {k for k, v in manifest["nodes"].items() if v["config"].get("pre-hook")}
        assert pre_hooked == ALLOWED_PRE_HOOKS, (target, pre_hooked)


def split_verbatim(sql):
    """[(is_verbatim, text)] for the hook: Jinja blocks and string literals, and the text between."""
    parts, position = [], 0
    for match in VERBATIM.finditer(sql):
        parts.append((False, sql[position:match.start()]))
        parts.append((True, match.group()))
        position = match.end()
    parts.append((False, sql[position:]))
    return parts


def normalized(sql):
    """The hook with each whitespace run outside literals and Jinja blocks made one space.
    No other character is changed, removed or added."""
    return "".join(text if verbatim else re.sub(r"\s+", " ", text) for verbatim, text in split_verbatim(sql)).strip()


def hook_matches_reviewed(sql):
    """Fail-closed: true only when the hook equals the reviewed hook apart from whitespace
    outside literals and Jinja blocks. A comment would change how a newline acts, so any
    comment fails, even one copied into both."""
    plain = "".join(text for verbatim, text in split_verbatim(sql) if not verbatim)
    if "--" in plain or "/*" in plain:
        return False
    return normalized(sql) == normalized(REVIEWED_POLICE_INCREMENTAL_PRE_HOOK)


def hook_shape_problems(sql):
    """Independent of the reviewed text: what makes the hook more than "build the temp table
    of affected keys from Bronze and this table, then delete those keys from this table"."""
    body = normalized(sql)
    wrapper = re.fullmatch(r"\{% if is_incremental\(\) %\} (.*) \{% endif %\}", body, re.DOTALL)
    if not wrapper:
        return ["not one {% if is_incremental() %} ... {% endif %} block"]
    body = wrapper.group(1)
    parts = split_verbatim(body)
    plain = " ".join(text for verbatim, text in parts if not verbatim)
    problems = [f"character {c!r}" for c in ('"', "$", "\\", "--", "/*") if c in plain]
    problems += [f"Jinja {text!r}" for verbatim, text in parts
                 if verbatim and text.startswith("{") and not ALLOWED_JINJA.match(text)]
    # statements: split on ; outside literals and Jinja
    statements, current = [], ""
    for verbatim, text in parts:
        if verbatim:
            current += text
            continue
        pieces = text.split(";")
        current += pieces[0]
        for piece in pieces[1:]:
            statements.append(current.strip())
            current = piece
    statements.append(current.strip())
    statements = [st for st in statements if st]
    prefixes = (f"create temporary table {TEMP_TABLE} on commit drop as ", "delete from {{ this }} where ")
    if len(statements) != 2 or not all(st.lower().startswith(pre) for st, pre in zip(statements, prefixes)):
        return problems + [f"statements are not exactly: {list(prefixes)}"]
    rest = " ".join(st[len(pre):] for st, pre in zip(statements, prefixes))
    rest_plain = " ".join(text for verbatim, text in split_verbatim(rest) if not verbatim)
    problems += [f"write verb {m.group(1)!r}" for m in WRITE_VERBS.finditer(rest_plain)]
    ctes = set(re.findall(r"(?:\bwith|,) (\w+) as \(", rest, re.IGNORECASE))
    readable = {"{{ this }}", "(", f"pg_temp.{TEMP_TABLE}", *ctes}
    for keyword, table in re.findall(r"\b(from|join) (\{\{.*?\}\}|\(|[\w.]+)", rest, re.IGNORECASE):
        if table not in readable and not table.startswith("{{ source('bronze', "):
            problems.append(f"reads {table!r}")
    return problems


def test_allowed_pre_hook_is_the_reviewed_hook(manifests):
    for target, manifest in manifests.items():
        hooks = manifest["nodes"][POLICE_INCREMENTAL]["config"]["pre-hook"]
        assert len(hooks) == 1, (target, hooks)
        assert hooks[0]["transaction"] is True, target
        assert hook_matches_reviewed(hooks[0]["sql"]), (target, normalized(hooks[0]["sql"]))
        assert hook_shape_problems(hooks[0]["sql"]) == [], (target, hook_shape_problems(hooks[0]["sql"]))


def test_reviewed_hook_passes_both_checks():
    assert hook_matches_reviewed(REVIEWED_POLICE_INCREMENTAL_PRE_HOOK)
    assert hook_shape_problems(REVIEWED_POLICE_INCREMENTAL_PRE_HOOK) == []


def test_reformatting_outside_literals_is_accepted():
    reformatted = "\n\n".join("    " + line.strip() for line in REVIEWED_POLICE_INCREMENTAL_PRE_HOOK.splitlines())
    assert hook_matches_reviewed(reformatted)
    assert hook_shape_problems(reformatted) == []


REVIEWED = REVIEWED_POLICE_INCREMENTAL_PRE_HOOK
DELETE = "delete from {{ this }}\n        where cad_number in"
END = "{% endif %}"
CHANGED_HOOKS = {
    "whitespace inside a string literal": REVIEWED.replace("24) }} hours'", "24) }}  hours'"),
    "comment added": REVIEWED.replace("union", "union -- note"),
    "Bronze source as delete target": REVIEWED.replace(DELETE, "delete from {{ source('bronze', 'police_raw') }}\n        where cad_number in"),
    "insert into Bronze source": REVIEWED.replace(END, "insert into {{ source('bronze', 'police_raw') }} select 1;\n" + END),
    "quoted schema.table target": REVIEWED.replace(DELETE, 'delete from "silver"."police_call"\n        where cad_number in'),
    "quoted mixed-case target": REVIEWED.replace(DELETE, 'delete from "Silver".police_call\n        where cad_number in'),
    "spaces around the dot": REVIEWED.replace(DELETE, "delete from silver . police_call\n        where cad_number in"),
    "unqualified target": REVIEWED.replace(DELETE, "delete from police_call\n        where cad_number in"),
    "unqualified table read": REVIEWED.replace("from new_rows\n        union", "from police_call\n        union"),
    "truncate added": REVIEWED.replace(END, "truncate police_call;\n" + END),
    "set search_path added": REVIEWED.replace(END, "set search_path = silver;\n" + END),
    "dynamic SQL in a DO block": REVIEWED.replace(END, "do $$ begin execute 'delete from silver.police_call'; end $$;\n" + END),
    "drop table added": REVIEWED.replace(END, "drop table silver.police_call;\n" + END),
    "alter table added": REVIEWED.replace(END, "alter table silver.police_call add column x int;\n" + END),
    "statement outside the incremental block": REVIEWED + "\ndelete from {{ this }};",
    "data-modifying CTE inside the allowed statement": REVIEWED.replace(
        "        )\n        select cad_number from new_rows",
        "        ), gone as (delete from police_call returning cad_number)\n        select cad_number from new_rows"),
    "ref() instead of source()": REVIEWED.replace("{{ source('bronze', 'police_raw') }}", "{{ ref('police_call') }}"),
    "other source": REVIEWED.replace("{{ source('bronze', 'police_raw') }}", "{{ source('ops', 'run_log') }}"),
}


@pytest.mark.parametrize("name", sorted(CHANGED_HOOKS))
def test_changed_hook_fails_the_reviewed_comparison(name):
    sql = CHANGED_HOOKS[name]
    assert sql != REVIEWED, f"{name}: the replacement did not apply"
    assert not hook_matches_reviewed(sql), name


@pytest.mark.parametrize("name", sorted(set(CHANGED_HOOKS) - {"whitespace inside a string literal"}))
def test_changed_hook_fails_the_shape_check(name):
    assert hook_shape_problems(CHANGED_HOOKS[name]), name


def test_no_snapshots_grants_or_packages(manifests):
    for name in ("packages.yml", "dependencies.yml"):
        assert not (DBT_DIR / name).exists(), name
    for target, manifest in manifests.items():
        assert not [k for k, v in manifest["nodes"].items() if v["resource_type"] == "snapshot"]
        granted = [k for k, v in manifest["nodes"].items() if v["config"].get("grants")]
        assert not granted, (target, granted)
        packages = {v["package_name"] for v in manifest["nodes"].values()}
        assert packages == {PROJECT}, (target, packages)


def test_no_test_stores_failures(manifests):
    for target, manifest in manifests.items():
        storing = [k for k, v in manifest["nodes"].items()
                   if v["resource_type"] == "test" and v["config"].get("store_failures")]
        assert not storing, (target, storing)


def test_no_model_overrides_database(manifests):
    for target, manifest in manifests.items():
        databases = ({v["database"] for v in manifest["nodes"].values() if v.get("database")}
                     | {v["database"] for v in manifest["sources"].values()})
        assert databases == {DUMMY_DATABASE}, (target, databases)


def test_profile_default_target_is_dev():
    profile = yaml.safe_load((DBT_DIR / "profiles.yml").read_text())[PROJECT]
    assert profile["target"] == "dev"
    assert profile["outputs"]["dev"]["schema"] == "dev_silver"
    assert profile["outputs"]["prod"]["schema"] == "silver"


# Mutation check: the isolation checks above must fail when the schema macro leaks.
PLAIN_SCHEMA_MACRO = """{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
"""
COPY_IGNORE = shutil.ignore_patterns("target", "target-host", "logs", "dbt_packages", ".user.yml")


def test_isolation_checks_fail_when_schema_macro_ignores_target(manifests, tmp_path_factory):
    """A copy of the dbt project whose generate_schema_name returns the plain schema name
    for every target: a dev build would then write to silver, gold, marts, ... The dev
    schema checks must fail on that manifest. No database; the real project is not changed."""
    copy = tmp_path_factory.mktemp("leaky_project") / "dbt"
    shutil.copytree(DBT_DIR, copy, ignore=COPY_IGNORE)
    (copy / "macros" / "generate_schema_name.sql").write_text(PLAIN_SCHEMA_MACRO)
    leaky = {"dev": parse_manifest("dev", tmp_path_factory, project_dir=copy),
             "prod": manifests["prod"]}

    leaked = {v["schema"] for v in writing_nodes(leaky["dev"]).values()} & PROD_SCHEMAS
    assert leaked, "the broken macro did not change the dev schemas"
    with pytest.raises(AssertionError):
        test_dev_target_writes_only_dev_schemas(leaky)
    with pytest.raises(AssertionError):
        test_each_dev_schema_is_dev_prefix_of_prod_schema(leaky)
    # the real project still passes
    test_dev_target_writes_only_dev_schemas(manifests)



def test_pipeline_health_reads_no_dbt_table(manifests):
    """pipeline_health, pipeline_run_status and pipeline_status are views; dbt drops a
    replaced relation with cascade, so they must read only sources (tables Python owns),
    never a model dbt rebuilds."""
    for target, manifest in manifests.items():
        for view in ("pipeline_health", "pipeline_run_status", "pipeline_status"):
            node = manifest["nodes"][f"model.{PROJECT}.{view}"]
            depends = node["depends_on"]["nodes"]
            assert node["config"]["materialized"] == "view", (target, view)
            assert depends and all(n.startswith("source.") for n in depends), (target, view, depends)


def test_accuracy_kpi_is_a_table_built_from_the_daily_accuracy(manifests):
    """The accuracy KPI reads the daily accuracy table; as a table (not a view) it survives
    the daily table's rebuild, and dbt builds it after the daily table."""
    nodes = manifests["prod"]["nodes"]
    kpi = nodes[f"model.{PROJECT}.mart_outlook_accuracy_kpi"]
    daily = nodes[f"model.{PROJECT}.mart_outlook_accuracy_daily"]
    assert kpi["config"]["materialized"] == "table"
    assert daily["config"]["materialized"] == "table"
    assert kpi["depends_on"]["nodes"] == [f"model.{PROJECT}.mart_outlook_accuracy_daily"]
    assert {kpi["schema"], daily["schema"]} == {"marts"}
