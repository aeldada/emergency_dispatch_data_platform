"""Compare logic and safety guard of
tests/integration/dev_isolation/check_dev_build_leaves_prod_unchanged.py.

No database: made-up snapshot pairs and a stub connection. The "fails" cases are the
negative tests for compare (a live negative test would need a write to a prod schema).
"""

import copy
import json

import pytest

from tests.integration.dev_isolation import check_dev_build_leaves_prod_unchanged as check

TABLE = dict(oid=101, filenode=101, kind="r", n_tup_ins=10, n_tup_upd=0, n_tup_del=0,
             viewdef_md5=None, rows=10)
VIEW = dict(oid=201, filenode=0, kind="v", n_tup_ins=0, n_tup_upd=0, n_tup_del=0,
            viewdef_md5="aaa", rows=None)
BEFORE = {
    "taken_at_utc": "2026-12-11T10:00:00+00:00",
    "schemas": ["bronze", "dev_ops", "marts", "ops", "public"],
    "relations": {
        "ops.run_log": dict(TABLE),
        "marts.mart_demand_hourly": dict(TABLE, oid=102, filenode=102, rows=500),
        "ops.pipeline_health": dict(VIEW),
    },
    "dev_relations": ["dev_ops.pipeline_run_row_count"],
}


def run_compare(tmp_path, after):
    b, a = tmp_path / "before.json", tmp_path / "after.json"
    b.write_text(json.dumps(BEFORE))
    a.write_text(json.dumps(after))
    return check.main(["compare", str(b), str(a)])


def after(change):
    snapshot = copy.deepcopy(BEFORE)
    change(snapshot)
    return snapshot


def test_identical_snapshots_pass(tmp_path, capsys):
    assert run_compare(tmp_path, copy.deepcopy(BEFORE)) == 0
    assert check.compare(BEFORE, copy.deepcopy(BEFORE)) == []
    assert "PASS" in capsys.readouterr().out


def test_changed_write_counter_fails(tmp_path, capsys):
    changed = after(lambda s: s["relations"]["ops.run_log"].update(n_tup_ins=11))
    assert run_compare(tmp_path, changed) == 1
    out = capsys.readouterr().out
    assert "DIFFERENCE ops.run_log: n_tup_ins 10 -> 11" in out


def test_changed_row_count_fails(tmp_path):
    changed = after(lambda s: s["relations"]["marts.mart_demand_hourly"].update(rows=499))
    assert run_compare(tmp_path, changed) == 1
    assert check.compare(BEFORE, changed) == ["marts.mart_demand_hourly: rows 500 -> 499"]


def test_changed_view_definition_fails(tmp_path):
    changed = after(lambda s: s["relations"]["ops.pipeline_health"].update(viewdef_md5="bbb"))
    assert run_compare(tmp_path, changed) == 1


def test_recreated_relation_fails(tmp_path):
    # same name, new oid and file node: dropped and created again
    changed = after(lambda s: s["relations"]["marts.mart_demand_hourly"].update(oid=999, filenode=999))
    assert run_compare(tmp_path, changed) == 1
    assert len(check.compare(BEFORE, changed)) == 2


def test_dropped_relation_fails(tmp_path):
    changed = after(lambda s: s["relations"].pop("ops.pipeline_health"))
    assert run_compare(tmp_path, changed) == 1
    assert check.compare(BEFORE, changed) == ["relation gone ops.pipeline_health"]


def test_new_relation_in_prod_schema_fails(tmp_path):
    changed = after(lambda s: s["relations"].update({"ops.pipeline_run_row_count": dict(TABLE, oid=300)}))
    assert run_compare(tmp_path, changed) == 1
    assert check.compare(BEFORE, changed) == ["new relation ops.pipeline_run_row_count"]


def test_new_relation_in_dev_schema_passes(tmp_path):
    def add_dev(s):
        s["schemas"].append("dev_marts")
        s["dev_relations"].append("dev_marts.mart_demand_hourly")
    assert run_compare(tmp_path, after(add_dev)) == 0


def test_new_non_dev_schema_fails(tmp_path):
    changed = after(lambda s: s["schemas"].append("silver_dev"))
    assert run_compare(tmp_path, changed) == 1
    assert check.compare(BEFORE, changed) == ["new schema silver_dev"]


class StubCursor:
    def __init__(self, log, running_rows):
        self.log, self.running_rows, self.result = log, running_rows, []

    def execute(self, sql):
        self.log.append(" ".join(sql.split()))
        if "from ops.run_log" in sql:
            self.result = self.running_rows
        elif "from pg_namespace" in sql and "pg_class" not in sql:
            self.result = [("ops",), ("dev_ops",)]
        elif "from pg_class" in sql:
            self.result = [("ops", "run_log", 1, 1, "r", 5, 0, 0, None),
                           ("dev_ops", "pipeline_run_row_count", 2, 2, "r", 34, 0, 0, None)]
        elif sql.startswith("select count(*)"):
            self.result = [(5,)]

    def fetchall(self):
        return self.result

    def fetchone(self):
        return self.result[0]


class StubConnection:
    def __init__(self, running_rows=()):
        self.log, self.running_rows, self.closed = [], list(running_rows), False

    def cursor(self):
        return StubCursor(self.log, self.running_rows)

    def close(self):
        self.closed = True


def test_snapshot_refuses_while_run_in_progress(tmp_path, capsys):
    conn = StubConnection(running_rows=[("scheduled__x", "dbt_build", "all", 1, "2026-12-11 14:31")])
    code = check.main(["snapshot", "--label", "before", "--out", str(tmp_path)], connect_fn=lambda: conn)
    assert code == 2
    assert "REFUSED" in capsys.readouterr().out
    assert list(tmp_path.iterdir()) == []
    assert not any("count(*) from \"" in s for s in conn.log)   # stopped before reading tables
    assert conn.closed


def test_snapshot_uses_read_only_session_and_skips_dev_details(tmp_path):
    conn = StubConnection()
    assert check.main(["snapshot", "--label", "before", "--out", str(tmp_path)], connect_fn=lambda: conn) == 0
    assert conn.log[0] == "set default_transaction_read_only = on"
    assert conn.log[1].startswith("set statement_timeout")
    assert not any(s.split()[0] in ("insert", "update", "delete", "create", "drop", "alter", "truncate")
                   for s in conn.log)
    snapshot = json.loads(next(tmp_path.iterdir()).read_text())
    assert set(snapshot["relations"]) == {"ops.run_log"}
    assert snapshot["dev_relations"] == ["dev_ops.pipeline_run_row_count"]
    assert snapshot["relations"]["ops.run_log"]["rows"] == 5


@pytest.mark.parametrize("schema,expected", [("dev_ops", True), ("ops", False), ("developer", False)])
def test_dev_schema_is_recognised_by_prefix(schema, expected):
    assert check.is_dev(schema) is expected
