"""Read-only checks of the Metabase dashboards through the Metabase REST API.

Subcommands:
  summary  lists the collection's dashboards and questions with their ids
  cards    runs every question through Metabase with its default filters; prints row counts
  compare  runs every question through Metabase for both departments and compares the values
           it shows with a direct query on the marts and ops tables, run as dashboard_reader
  reviewer logs in as the view-only reviewer and checks: not an admin, sees the dashboard and
           its question results, cannot run its own SQL, cannot change a question, sees no
           other collection
  filters  runs every card the way the page does (through the dashboard, with the dashboard
           filter value set) for each department and each response time measure, and checks
           that exactly the connected cards change

Nothing in Metabase or the warehouse is changed. Settings come from .env as for
setup_metabase.py; compare also uses PG_HOST, PG_PORT, PG_DATABASE.
Exits with 1 when a question fails, returns no rows, or a comparison differs.

Usage, from the repo root:
    python -m dashboard.verify_metabase summary
    python -m dashboard.verify_metabase cards
    python -m dashboard.verify_metabase compare
    python -m dashboard.verify_metabase filters
    python -m dashboard.verify_metabase reviewer
"""

import itertools
import sys
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path

import psycopg
from dotenv import dotenv_values

from dashboard.manifest import load_manifest
from dashboard.setup_metabase import DEFAULT_METABASE_URL, READER_ROLE, MetabaseClient, as_list

REPO_DIR = Path(__file__).resolve().parent.parent
DEPARTMENTS = ("Fire/EMS", "Police")
MEASURES = {"call to arrival": "c2a", "dispatch to arrival": "d2a"}

LATEST_COMPLETE_MONTHS = """
    select period_start from marts.mart_response_time
    where level = 'month_citywide_all' and department = %(department)s and is_period_complete
    order by period_start desc limit %(months)s
"""
LATEST_COMPLETE_YEAR = """
    select extract(year from max(period_start))::integer from marts.mart_response_time
    where level = 'year_citywide_all' and department = %(department)s and is_period_complete
"""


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


def template_tags_by_name(card):
    """The question's SQL variables by name. Metabase returns the stored query either with a
    'native' part (tags by name) or as a list of stages (tags as a list)."""
    query = card["dataset_query"]
    if "native" in query:
        return query["native"]["template-tags"]
    tags = query["stages"][0]["template-tags"]
    return {tag["name"]: tag for tag in tags} if isinstance(tags, list) else tags


def run_card(client, card_id, filters=None):
    """Run a question through Metabase; filters maps variable name to value."""
    tags = template_tags_by_name(client.get(f"/card/{card_id}")) if filters else {}
    parameters = [
        {
            "id": tags[name]["id"],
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


def number(value):
    """Compare numbers from Metabase (JSON floats) and Postgres (Decimal) at one decimal,
    rounding halves up as Postgres round() does."""
    return None if value is None else Decimal(str(value)).quantize(Decimal("0.1"), rounding=ROUND_HALF_UP)


def day(value):
    return str(value)[:10]


def direct_checks(conn, department, measure):
    """Yield (question title, filters, value from the Metabase rows, value from a direct query)."""
    m = MEASURES[measure]
    args = {"department": department}
    filters = {"department": department, "response_time_measure": measure}

    months = [r[0] for r in conn.execute(LATEST_COMPLETE_MONTHS, {**args, "months": 2}).fetchall()]
    medians = dict(conn.execute(
        "select period_start, c2a_median_s / 60.0 from marts.mart_response_time "
        "where level = 'month_citywide_all' and department = %(department)s "
        "and period_start = any(%(months)s)",
        {**args, "months": months},
    ).fetchall())
    latest = months[0]
    yield ("Median call to arrival · last month", {"department": department},
           lambda rows: [(r["month"], number(r["median_minutes"])) for r in rows],
           [(latest.strftime("%B %Y"), number(medians[latest]))])

    # The department outlook's rule written out independently: per department effect of this
    # department, the smaller of the two values when both have the same sign. Service and
    # call-type effects never apply.
    direct = conn.execute(
        """
        select i.factor, i.target_name,
               case when abs(i.effect_full_pct) <= abs(i.effect_out_of_sample_pct)
                    then i.effect_full_pct else i.effect_out_of_sample_pct end
        from marts.mart_weather_impact i
        where i.effect_full_pct * i.effect_out_of_sample_pct > 0
          and i.target_level = 'department' and i.target_name = %(department)s
        """,
        args,
    ).fetchall()
    weather = {"rain": "Rain", "gust": "Wind gusts"}
    expected = sorted((weather[factor], name, number(value)) for factor, name, value in direct) or [
        ("No measured effect", f"{department} · no stable weather effect measured", number(0))]
    yield ("Weather effect on calls per hour (%)", {"department": department},
           lambda rows: sorted(
               (r["weather"], r["applies_to"].split(" · ")[1].split(",")[0], number(r["effect_pct"]))
               if r["weather"] != "No measured effect" else (r["weather"], r["applies_to"], number(r["effect_pct"]))
               for r in rows),
           expected)

    year = conn.execute(LATEST_COMPLETE_YEAR, args).fetchone()[0]
    # Average calls per weekday-hour slot over the 12 latest complete months; the days of each
    # weekday are counted from the calendar, not from the data.
    slots = conn.execute(
        """
        with latest as (""" + LATEST_COMPLETE_MONTHS.replace("%(months)s", "1") + """),
        period as (select (period_start - interval '11 months')::date as first_day,
                          (period_start + interval '1 month' - interval '1 day')::date as last_day
                   from latest),
        calendar as (select extract(isodow from d)::integer as weekday_number, count(*) as days
                     from period, generate_series(first_day, last_day, interval '1 day') d group by 1)
        select m.weekday, m.weekday_number, m.hour_of_day, sum(m.demand_calls)::numeric / max(c.days)
        from marts.mart_demand_hourly m
        join period p on m.date_local between p.first_day and p.last_day
        join calendar c on c.weekday_number = m.weekday_number
        where m.department = %(department)s
        group by m.weekday, m.weekday_number, m.hour_of_day
        """,
        args,
    ).fetchall()
    weekday, _, hour, average = sorted(slots, key=lambda s: (-s[3], s[1], s[2]))[0]
    yield ("Busiest hour · last 12 months", {"department": department},
           lambda rows: (rows[0]["busiest_weekday_and_hour"], number(rows[0]["average_calls"])),
           (f"{weekday[:3]} {hour:02d}:00", number(average)))

    for stat in ("median", "p90"):
        months = [r[0] for r in conn.execute(LATEST_COMPLETE_MONTHS, {**args, "months": 24}).fetchall()]
        direct = conn.execute(
            f"select period_start, {m}_{stat}_s / 60.0 from marts.mart_response_time "
            "where level = 'month_citywide_all' and department = %(department)s "
            "and period_start = any(%(months)s) order by period_start",
            {**args, "months": months},
        ).fetchall()
        title = ("Median response time per month (minutes)" if stat == "median"
                 else "90th percentile (P90) response time per month (minutes)")
        yield (title, filters,
               lambda rows, stat=stat: [(day(r["month"]), number(r[f"{stat}_minutes"])) for r in rows],
               [(day(d), number(v)) for d, v in direct])

    month = conn.execute(LATEST_COMPLETE_MONTHS, {**args, "months": 1}).fetchone()[0]
    direct = conn.execute(
        f"select area, {m}_n_used, {m}_median_s / 60.0 from marts.mart_response_time "
        "where level = 'month_area_all' and department = %(department)s and period_start = %(month)s "
        f"and {m}_median_s is not null and {m}_n_used >= 30 order by {m}_median_s desc, area limit 10",
        {**args, "month": month},
    ).fetchall()
    yield ("Slowest areas, latest complete month (median minutes, areas with 30 or more calls)", filters,
           lambda rows: [(r["area_label"], number(r["median_minutes"])) for r in rows],
           [(f"{area} ({used} calls)", number(minutes)) for area, used, minutes in direct])

    direct = conn.execute(
        f"select area, {m}_n_used from marts.mart_response_time "
        "where level = 'month_area_all' and department = %(department)s and period_start = %(month)s "
        f"and {m}_n_used < 30 order by {m}_n_used, area",
        {**args, "month": month},
    ).fetchall()
    yield ("Areas with too few calls to rank, latest complete month", filters,
           lambda rows: [(r["area"], r["calls_used"]) for r in rows],
           [tuple(row) for row in direct])

    weekdays = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
    cells = {(day_number, slot_hour): number(value) for _, day_number, slot_hour, value in slots}
    yield ("Average calls per week by hour and weekday (last 12 months)", {"department": department},
           lambda rows: [[r["hour_of_day"]] + [number(r[w]) for w in weekdays] for r in rows],
           [[slot_hour] + [cells.get((day_number, slot_hour)) for day_number in range(1, 8)]
            for slot_hour in range(24)])

    months = [r[0] for r in conn.execute(LATEST_COMPLETE_MONTHS, {**args, "months": 24}).fetchall()]
    total = conn.execute(
        "select sum(demand_calls) from marts.mart_demand_hourly where department = %(department)s "
        "and make_date(year, month, 1) = any(%(months)s)",
        {**args, "months": months},
    ).fetchone()[0]
    yield ("Calls per month, 24 latest complete months", {"department": department},
           lambda rows: (len(rows), sum(r["calls"] for r in rows)),
           (24, total))

    # Expected calls from today (San Francisco local date), baseline only.
    days = conn.execute(
        "select date_local, sum(expected_calls) from marts.mart_outlook_department_hourly"
        " where department = %(department)s"
        " and date_local >= (now() at time zone 'America/Los_Angeles')::date"
        " group by date_local order by date_local",
        args,
    ).fetchall()
    total = sum(calls for _, calls in days)
    yield ("Expected calls", {"department": department},
           lambda rows: (number(rows[0]["expected_calls"]), rows[0]["date_range"].endswith(f"({len(days)} days)")
                         if days else rows[0]["date_range"]),
           (number(round(total)) if days else None, True if days else "no outlook day from today on"))
    yield ("Expected calls per day · next 7 days, from today", {"department": department},
           lambda rows: [(r["day"], number(r["expected_calls"])) for r in rows],
           [(f"{d:%a %b} {d.day}", number(round(calls))) for d, calls in days])


def page_checks(conn):
    """Checks of the questions without a department or measure filter."""
    count = conn.execute(
        "select count(*) from marts.mart_weather_impact where target_level = 'call_type'"
    ).fetchone()[0]
    yield ("Call-type weather effects (not applied in the outlook)", {}, lambda rows: len(rows), count)

    status, ended = conn.execute(
        "select status, coalesce(to_char(ended_at_utc, 'YYYY-MM-DD HH24:MI') || ' UTC', 'not ended')"
        " from ops.pipeline_status"
    ).fetchone()
    yield ("Latest pipeline run", {},
           lambda rows: (rows[0]["status"], rows[0]["ended"], set(rows[0])),
           (status, ended, {"status", "ended"}))
    yield ("Pipeline status", {}, lambda rows: (len(rows), rows[0]["status"]), (1, status))

    runs, with_retries = conn.execute(
        "select count(*), count(*) filter (where retries > 0) from"
        " (select retries from ops.pipeline_run_status order by started_at_utc desc limit 20) r"
    ).fetchone()
    yield ("Recent pipeline runs (retries and reruns)", {},
           lambda rows: (len(rows), sum(1 for r in rows if r["retries"] > 0)), (runs, with_retries))

    freshness = conn.execute(
        "select source, freshness_status from ops.pipeline_health"
        " where step = 'load_to_postgres' and source <> 'all' order by source"
    ).fetchall()
    yield ("Source freshness (times in UTC)", {}, lambda rows: [(r["source"], r["freshness_status"]) for r in rows],
           [tuple(row) for row in freshness])

    counted_run = "(select run_id from ops.pipeline_run_row_count order by measured_at_utc desc limit 1)"
    total, quarantined = conn.execute(
        f"select coalesce(sum(row_count), 0), coalesce(sum(row_count) filter (where layer = 'quarantine'), 0)"
        f" from ops.pipeline_run_row_count where run_id = {counted_run}"
    ).fetchone()
    sources = ("fire_ems", "police", "weather_history", "weather_forecast")
    yield ("Rows per layer, latest run with stored counts", {},
           lambda rows: sum(r[s] or 0 for r in rows for s in sources), total)
    yield ("Quarantined rows per source and rule", {},
           lambda rows: sum(r["row_count"] for r in rows), quarantined)

    nodes, not_passed = conn.execute(
        """
        with run as (select run_id from ops.dbt_node_result where step = 'dbt_build'
                     order by recorded_at_utc desc limit 1)
        select count(*), count(*) filter (where status not in ('success', 'pass'))
        from ops.dbt_node_result n join run using (run_id)
        where n.attempt = (select max(a.attempt) from ops.dbt_node_result a
                           where a.run_id = n.run_id and a.step = n.step)
        """
    ).fetchone()
    yield ("dbt results by node type", {},
           lambda rows: (sum(r["nodes"] for r in rows), sum(r["nodes"] - r["passed"] for r in rows)),
           (nodes, not_passed))

    counts_run, dbt_run = conn.execute(
        f"select {counted_run},"
        " (select run_id from ops.dbt_node_result where step = 'dbt_build' order by recorded_at_utc desc limit 1)"
    ).fetchone()

    def label(run_id):
        kind, _, stamp = run_id.partition("__")
        return f"{kind} {stamp[:16]}"
    yield ("Runs shown in the counts and dbt results below", {},
           lambda rows: (rows[0]["counts_run"], rows[0]["dbt_results_run"]), (label(counts_run), label(dbt_run)))

    lead_day_rows, labels = conn.execute(
        "select count(*), string_agg(distinct adjusted_label, ',' order by adjusted_label)"
        " from marts.mart_outlook_accuracy_kpi where breakdown = 'lead day'"
    ).fetchone()
    yield ("Forecast accuracy by lead day (WAPE %, latest 28 issue dates)", {},
           lambda rows: (len(rows), ",".join(sorted({r["adjusted_label"] for r in rows}))),
           (lead_day_rows, labels))


def compare(client, manifest, env):
    _, card_ids = collection_content(client, manifest["collection"])
    failures = 0
    with psycopg.connect(
        host=env["PG_HOST"], port=env["PG_PORT"], dbname=env["PG_DATABASE"],
        user=READER_ROLE, password=env["DASHBOARD_READER_PASSWORD"],
    ) as conn:
        checks = list(page_checks(conn))
        for department in DEPARTMENTS:
            for measure in MEASURES:
                checks.extend(direct_checks(conn, department, measure))
        seen = set()
        for title, filters, shown_from_rows, direct in checks:
            key = (title, tuple(sorted(filters.items())))
            if key in seen:
                continue
            seen.add(key)
            shown = shown_from_rows(run_card(client, card_ids[title], filters))
            same = shown == direct
            failures += 0 if same else 1
            label = ", ".join(str(v) for v in filters.values()) or "no filter"
            print(f"{'PASS' if same else 'FAIL'}  {title} [{label}]\n      Metabase: {shown}\n      direct:   {direct}")
    print(f"{failures} comparison(s) differ")
    return 1 if failures else 0


def run_dashcard(client, dashboard_id, dashcard, values):
    """Run a dashboard card as the page does: through the dashboard, with the values of the
    dashboard filters that are connected to it; values maps filter id to the chosen value."""
    parameters = [
        {"id": m["parameter_id"], "type": "string/=", "value": [values[m["parameter_id"]]], "target": m["target"]}
        for m in dashcard.get("parameter_mappings") or []
        if m["parameter_id"] in values
    ]
    result = client.post(
        f"/dashboard/{dashboard_id}/dashcard/{dashcard['id']}/card/{dashcard['card_id']}/query",
        {"parameters": parameters},
    )
    if result.get("status") not in (None, "completed") or result.get("error"):
        raise RuntimeError(result.get("error") or result.get("status"))
    return result["data"]["rows"]


def filters(client, manifest):
    """Switch each dashboard filter between its values and report which cards change."""
    dashboards, _ = collection_content(client, manifest["collection"])
    failures = 0
    for page in manifest["dashboards"]:
        dashboard = client.get(f"/dashboard/{dashboards[page['name']]}")
        by_slug = {p["slug"]: p for p in dashboard["parameters"]}
        print(f"dashboard filters: {[p['name'] for p in dashboard['parameters']]}")
        for flt in page["filters"]:
            parameter = by_slug.get(flt["name"])
            if parameter is None:
                failures += 1
                print(f"FAIL  filter '{flt['label']}' is missing on the dashboard")
                continue
            if flt.get("on_heading"):
                on = [dc["visualization_settings"].get("text") for dc in dashboard["dashcards"]
                      if parameter["id"] in (dc.get("inline_parameters") or [])]
                ok = on == [flt["on_heading"]]
                failures += 0 if ok else 1
                print(f"{'PASS' if ok else 'FAIL'}  filter '{flt['label']}' sits on heading(s) {on}")
            # The other filters take each of their values in turn: a connected card has to change
            # for at least one of them (for one department two measures can give the same rows).
            others = [(by_slug[o["name"]]["id"], o["values"]) for o in page["filters"]
                      if o is not flt and o["name"] in by_slug]
            settings = [dict(zip([pid for pid, _ in others], combination))
                        for combination in itertools.product(*[values for _, values in others])]
            first, second = flt["values"][0], flt["values"][1]
            for dashcard in sorted(dashboard["dashcards"], key=lambda dc: (dc["row"], dc["col"])):
                if dashcard.get("card_id") is None:
                    continue
                connected = any(m["parameter_id"] == parameter["id"] for m in dashcard.get("parameter_mappings") or [])
                changed_for = []
                for other in settings:
                    rows_first = run_dashcard(client, dashboard["id"], dashcard, {**other, parameter["id"]: first})
                    rows_second = run_dashcard(client, dashboard["id"], dashcard, {**other, parameter["id"]: second})
                    if rows_first != rows_second:
                        changed_for.append(", ".join(other.get(pid) for pid, _ in others) or "-")
                changed = bool(changed_for)
                ok = changed == connected
                failures += 0 if ok else 1
                print(f"{'PASS' if ok else 'FAIL'}  {flt['label']}: {first} -> {second}  "
                      f"connected={connected!s:5} changed={changed!s:5} (with {changed_for or 'no other setting'})  "
                      f"{dashcard['card']['name']}")
    print(f"{failures} filter check(s) failed")
    return 1 if failures else 0


def reviewer(admin, manifest, env):
    """Check what the view-only reviewer can and cannot do, logged in as the reviewer."""
    from dashboard.setup_metabase import REVIEWER_EMAIL

    dashboards, card_ids = collection_content(admin, manifest["collection"])
    client = MetabaseClient(env.get("METABASE_URL") or DEFAULT_METABASE_URL)
    client.session_id = client.post(
        "/session", {"username": REVIEWER_EMAIL, "password": env["METABASE_REVIEWER_PASSWORD"]})["id"]
    database_id = next(d["id"] for d in as_list(admin.get("/database")) if d["name"] == manifest["database_name"])
    any_card = next(iter(card_ids.values()))
    any_dashboard = next(iter(dashboards.values()))

    def refused(method, path, body=None):
        try:
            client.request(method, path, body)
            return False
        except RuntimeError as error:
            return " 403 " in str(error) or " 401 " in str(error) or "permissions" in str(error).lower()

    def allowed(call):
        try:
            call()
            return True
        except RuntimeError:
            return False

    current = client.get("/user/current")
    names = [c["name"] for c in as_list(client.get("/collection")) if not c.get("personal_owner_id")]
    checks = [
        ("is not an admin", current["is_superuser"] is False),
        ("sees the dashboard", allowed(lambda: client.get(f"/dashboard/{any_dashboard}"))),
        ("sees question results", allowed(lambda: run_card(client, any_card))),
        ("cannot run its own SQL", refused("POST", "/dataset", {"database": database_id, "type": "native",
                                                                "native": {"query": "select 1"}})),
        ("cannot change a question", refused("PUT", f"/card/{any_card}", {"name": "changed by reviewer"})),
        ("cannot change the dashboard", refused("PUT", f"/dashboard/{any_dashboard}", {"name": "changed"})),
        ("sees only the dashboard collection", [n for n in names if n != "Our analytics"] == [manifest["collection"]]),
    ]
    failures = 0
    for name, ok in checks:
        failures += 0 if ok else 1
        print(f"{'PASS' if ok else 'FAIL'}  reviewer {name}")
    print(f"collections the reviewer sees: {names}")
    print(f"{failures} reviewer check(s) failed")
    return 1 if failures else 0


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("summary", "cards", "compare", "filters", "reviewer"):
        print(__doc__, file=sys.stderr)
        return 2
    env = dotenv_values(REPO_DIR / ".env")
    manifest = load_manifest()
    client = connect(env)
    if sys.argv[1] == "summary":
        return summary(client, manifest)
    if sys.argv[1] == "cards":
        return cards(client, manifest)
    if sys.argv[1] == "filters":
        return filters(client, manifest)
    if sys.argv[1] == "reviewer":
        return reviewer(client, manifest, env)
    return compare(client, manifest, env)


if __name__ == "__main__":
    sys.exit(main())
