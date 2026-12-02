"""Shared helpers: logging (UTC), token handling, GET with retries/backoff."""
import json, time
from datetime import datetime, timezone
from pathlib import Path
import requests

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"; DATA = HERE / "data"
LOG = RESULTS / "pre-dev-log.md"
SF = "https://data.sf.gov/resource/{}.json"
FIRE, POLICE = "nuek-vuh3", "2zdj-bwza"
ENV_CANDIDATES = [HERE / ".env", HERE.parent.parent / ".env", Path.home() / "Downloads" / ".env"]

def log(msg):
    line = f"- {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S')} UTC: {msg}"
    with LOG.open("a") as f: f.write(line + "\n")
    print(line, flush=True)

SESSION = requests.Session()
TOKEN_USED = False

def _read_token():
    for p in ENV_CANDIDATES:
        if p.exists():
            for line in p.read_text().splitlines():
                k, _, v = line.partition("=")
                if k.strip() == "SODA_APP_TOKEN" and v.strip().strip("'\""):
                    return p, v.strip().strip("'\"")
    return None, None

def init_token():
    """Use the token only if data.sf.gov accepts it. Never prints the token."""
    global TOKEN_USED
    src, tok = _read_token()
    if not tok:
        log("No SODA_APP_TOKEN found in " + ", ".join(str(p) for p in ENV_CANDIDATES) + "; running anonymously.")
        return False
    r = requests.get(SF.format(FIRE), params={"$limit": 1}, headers={"X-App-Token": tok}, timeout=60)
    if r.status_code == 200:
        SESSION.headers["X-App-Token"] = tok; TOKEN_USED = True
        log(f"SODA_APP_TOKEN from {src} accepted; sending X-App-Token.")
    else:
        msg = ""
        try: msg = r.json().get("message", "")
        except Exception: pass
        log(f"SODA_APP_TOKEN from {src} rejected (HTTP {r.status_code}: {msg}); running anonymously.")
    return TOKEN_USED

def get(url, params=None, tries=6, timeout=300, raw=False):
    for attempt in range(tries):
        try:
            r = SESSION.get(url, params=params, timeout=timeout)
            if r.status_code == 429 or r.status_code >= 500:
                raise requests.HTTPError(f"HTTP {r.status_code}")
            if r.status_code >= 400:
                raise ValueError(f"HTTP {r.status_code}: {r.text[:300]}")
            return r if raw else r.json()
        except requests.RequestException as e:
            if attempt == tries - 1: raise
            wait = 2 ** attempt * 2
            log(f"retry {attempt + 1}/{tries - 1} after {e} (sleep {wait}s)")
            time.sleep(wait)

def soql(ds, **p):
    return get(SF.format(ds), {f"${k}": v for k, v in p.items()})

def save(name, obj): (DATA / f"{name}.json").write_text(json.dumps(obj, indent=1, default=str))
def load(name):
    p = DATA / f"{name}.json"
    return json.loads(p.read_text()) if p.exists() else None
