"""Run every dashboard question as the read-only role and report its row count.

Each question runs with the filter defaults of its page and no optional filter set, the
same SQL Metabase runs when the page first opens. Connects to the warehouse on the host
(PG_HOST, PG_PORT, PG_DATABASE from .env) as dashboard_reader with DASHBOARD_READER_PASSWORD.
Exits with 1 when a question fails or returns no rows.

Usage, from the repo root:
    python -m dashboard.check_questions
"""

import sys
import time
from pathlib import Path

import psycopg
from dotenv import dotenv_values

from dashboard.manifest import load_manifest, render_with_defaults

REPO_DIR = Path(__file__).resolve().parent.parent
READER_ROLE = "dashboard_reader"


def main():
    env = dotenv_values(REPO_DIR / ".env")
    manifest = load_manifest()
    failures = 0
    with psycopg.connect(
        host=env["PG_HOST"],
        port=env["PG_PORT"],
        dbname=env["PG_DATABASE"],
        user=READER_ROLE,
        password=env["DASHBOARD_READER_PASSWORD"],
        autocommit=True,
    ) as conn:
        for page in manifest["dashboards"]:
            for card in page["cards"]:
                sql = render_with_defaults(card["sql"], page["filters"])
                started = time.monotonic()
                try:
                    rows = conn.execute(sql).fetchall()
                    seconds = time.monotonic() - started
                    status = "ok" if rows else "NO ROWS"
                    failures += 0 if rows else 1
                    print(f"{status:8} {len(rows):6} rows {seconds:6.2f}s  {page['name']} / {card['title']}")
                except psycopg.Error as error:
                    failures += 1
                    print(f"{'ERROR':8} {page['name']} / {card['title']}: {error}".strip())
    print(f"{failures} question(s) failed or returned no rows")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
