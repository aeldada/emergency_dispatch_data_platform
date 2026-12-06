"""Stage 2 read-only checks: T2-01, T2-02, T2-03, T2-04, T2-05, T2-08, T2-09.

Reads S3 (list + manifests) and Postgres; changes nothing.
Run from the repo root:  python -m tests.integration.s3_to_postgres.check_s3_matches_postgres
Exit code 1 if any check fails.
"""

import json
import os

import psycopg

from tests.integration.s3_to_postgres._common import (
    SERVER_BACKFILL_ROWS, SOURCES, mark, pg_connect, s3_client, s3_keys,
)


def check_password_login():
    """T2-01: login over TCP on PG_HOST:PG_PORT (from the Mac) with PG_PASSWORD works,
    and a wrong password is rejected, so the password is really checked."""
    with pg_connect() as conn:
        user, addr = conn.execute("SELECT current_user, inet_server_addr()::text").fetchone()
    try:
        psycopg.connect(host=os.environ["PG_HOST"], port=os.environ["PG_PORT"],
                        user=os.environ["PG_USER"], dbname=os.environ["PG_DATABASE"],
                        password="deliberately-wrong-password").close()
        wrong_rejected = False
    except psycopg.OperationalError as e:
        wrong_rejected = "password authentication failed" in str(e)
    ok = bool(user) and wrong_rejected
    print(f"T2-01 login ok via {addr}; wrong password rejected={wrong_rejected} -> {mark(ok)}")
    return ok


def checks_per_source(conn, s3, bucket, src):
    q = lambda sql, *a: conn.execute(sql, a).fetchall()  # noqa: E731
    t = f"bronze.{src}_raw"
    results = []
    print(f"\n######## {src}")

    # T2-02: ledger file count = .json objects under raw/<source>/
    n_s3 = len(s3_keys(s3, bucket, f"raw/{src}/", ".json"))
    n_led = q("SELECT count(*) FROM bronze.loaded_files WHERE source=%s", src)[0][0]
    results.append(n_s3 == n_led)
    print(f"T2-02 S3 .json objects={n_s3} ledger files={n_led} -> {mark(results[-1])}")

    # T2-03: sum(ledger.row_count) = count(*) in the table
    led_rows = q("SELECT coalesce(sum(row_count),0) FROM bronze.loaded_files WHERE source=%s", src)[0][0]
    tbl_rows = q(f"SELECT count(*) FROM {t}")[0][0]
    results.append(led_rows == tbl_rows)
    print(f"T2-03 sum(ledger.row_count)={led_rows} count(*) {t}={tbl_rows} -> {mark(results[-1])}")

    # T2-04: backfill rows = server count
    for part, files, rows in q(f"""
            SELECT CASE WHEN source_file LIKE '%%/undated/%%'  THEN 'undated'
                        WHEN source_file LIKE '%%/backfill/%%' THEN 'backfill months'
                        WHEN source_file LIKE '%%load_date=%%' THEN 'daily runs' ELSE 'other' END,
                   count(DISTINCT source_file), count(*)
            FROM {t} GROUP BY 1 ORDER BY 1"""):
        print(f"      part {part}: files={files} rows={rows}")
    bf = q(f"SELECT count(*) FROM {t} WHERE source_file LIKE '%%/backfill/%%'")[0][0]
    exp = SERVER_BACKFILL_ROWS[src]
    results.append(bf == exp)
    print(f"T2-04 backfill rows={bf} server={exp} diff={bf - exp} -> {mark(results[-1])}")

    # T2-05: rows per file in the ledger = "rows" in the S3 manifests
    manifest, conflicts = {}, []
    mkeys = s3_keys(s3, bucket, f"manifests/{src}/", ".jsonl")
    for mk in mkeys:
        for line in s3.get_object(Bucket=bucket, Key=mk)["Body"].read().decode().splitlines():
            if line.strip():
                d = json.loads(line)
                f = d["file"].removeprefix("raw/")
                if f in manifest and manifest[f] != d["rows"]:
                    conflicts.append((f, manifest[f], d["rows"], mk))
                manifest[f] = d["rows"]
    ledger = dict(q("SELECT source_file, row_count FROM bronze.loaded_files WHERE source=%s", src))
    mism = [(f, ledger.get(f), manifest.get(f))
            for f in sorted(set(ledger) | set(manifest)) if ledger.get(f) != manifest.get(f)]
    results.append(not mism)
    print(f"T2-05 manifest files={len(mkeys)} manifest entries={len(manifest)} ledger entries={len(ledger)} "
          f"mismatches={len(mism)} conflicting manifest lines={len(conflicts)} -> {mark(results[-1])}")
    for f, lr, mr in mism[:20]:
        print(f"      mismatch file={f} ledger_rows={lr} manifest_rows={mr}")
    for c in conflicts[:20]:
        print(f"      conflicting manifest line: {c}")

    # T2-08: no NULL record / source_file; file_row = 1..n gapless per file
    nulls = q(f"SELECT count(*) FILTER (WHERE record IS NULL), "
              f"count(*) FILTER (WHERE source_file IS NULL) FROM {t}")[0]
    gaps = q(f"""SELECT count(*) FROM (
                   SELECT min(file_row) mn, max(file_row) mx, count(*) c, count(DISTINCT file_row) d
                   FROM {t} GROUP BY source_file) s
                 WHERE mn <> 1 OR mx <> c OR d <> c""")[0][0]
    results.append(tuple(nulls) == (0, 0) and gaps == 0)
    print(f"T2-08 null record={nulls[0]} null source_file={nulls[1]} "
          f"files with file_row not 1..n gapless={gaps} -> {mark(results[-1])}")

    # T2-09: one sample record, JSON keys only (no values)
    sf, fr, keys = q(f"""SELECT source_file, file_row,
                           (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(record) k)
                         FROM {t} WHERE file_row = 1 ORDER BY source_file LIMIT 1""")[0]
    print(f"T2-09 sample {sf} row {fr} keys ({len(keys)}): {', '.join(keys)}")
    return all(results)


def main():
    s3, bucket = s3_client()          # loads .env first
    ok = check_password_login()
    with pg_connect() as conn:
        for src in SOURCES:
            ok = checks_per_source(conn, s3, bucket, src) and ok
    print(f"\nOVERALL -> {mark(ok)}")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
