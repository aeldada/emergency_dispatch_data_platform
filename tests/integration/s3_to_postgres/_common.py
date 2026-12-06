"""Shared helpers for the Stage 2 Bronze integration checks (T2-xx).

Paths are relative to the repo root (PR-02). Credentials come only from .env via
load_config() / load_dotenv(): AWS keys for S3, PG_* for Postgres. Nothing is printed
that contains a secret.
"""

import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

import boto3  # noqa: E402

from src.config import load_config  # noqa: E402  (also loads .env)
from src.localwarehouse.load_s3_to_postgres import SOURCES, pg_connect  # noqa: E402

LOADER = [sys.executable, "-m", "src.localwarehouse.load_s3_to_postgres"]

# Server counts of the full-history backfill (owner, 2026-11-25)
SERVER_BACKFILL_ROWS = {"fire_ems": 7_507_522, "police": 8_035_041}


def s3_client():
    """(s3 client, bucket) with the pipeline identity from .env (PR-01)."""
    cfg = load_config()
    return boto3.client("s3", region_name=cfg["aws"]["region"]), cfg["aws"]["bucket"]


def s3_keys(s3, bucket, prefix, suffix):
    keys = []
    for page in s3.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        keys += [o["Key"] for o in page.get("Contents", []) if o["Key"].endswith(suffix)]
    return keys


def run_loader(source, log_path):
    """Run the loader for one source, output to log_path; return the exit code."""
    with open(log_path, "w") as f:
        return subprocess.run([*LOADER, "--source", source], cwd=REPO_ROOT,
                              stdout=f, stderr=subprocess.STDOUT).returncode


def log_lines(log_path, word):
    """Loader log lines containing ' loaded ' / ' skipped ' / ' summary '."""
    with open(log_path) as f:
        return [line.rstrip() for line in f if f" {word} " in line]


def mark(ok):
    return "PASS" if ok else "FAIL"
