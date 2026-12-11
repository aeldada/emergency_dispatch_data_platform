"""Dev/prod isolation of the dbt project, checked from the parsed manifests.

Runs `dbt parse` once per target (dev, prod) with dummy PG_* values: dbt parse does not
connect to the database, so no credentials are needed and nothing is written outside a
temporary folder. Skipped when dbt is not installed.

The live proof (snapshot, dev build, snapshot, compare) is the read-only script
tests/integration/dev_isolation/check_dev_build_leaves_prod_unchanged.py.
"""

import json
import os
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
        hooked = [k for k, v in manifest["nodes"].items()
                  if v["config"].get("pre-hook") or v["config"].get("post-hook")]
        assert not hooked, (target, hooked)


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
