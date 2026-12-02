"""P20 rerun (2026-11-13): ORIGINAL V0 rule and period, CORRECTED precipitation join (W02).

Rule (unchanged, WEATHER_TESTS.md): used if |effect| >= 5% over 2024-2025 AND the
out-of-sample effect (baseline 2024, measured 2025) has the same sign and |effect| >= 5%.
Testable class = at least 50 hours in 2024-2025.

Join: calls in local hour [h, h+1) -> convert h to UTC -> precipitation labelled h+1 (UTC).
Open-Meteo precipitation is the sum over the preceding hour, so label h+1 covers [h, h+1).

Inputs: raw files from the 2026-11-10 download (data/raw/manifest.json); SHA-256 verified.
Usage:  python p20_rerun.py metadata   # fetch portal column metadata (raw + manifest)
        python p20_rerun.py run        # offline analysis, writes results/run_2026-11-13/
"""
import hashlib, json, os, sys
from datetime import datetime, timezone
from pathlib import Path
from zoneinfo import ZoneInfo
import numpy as np, pandas as pd, requests, yaml

H = Path(__file__).resolve().parent
ROOT = H.parent.parent
C = yaml.safe_load((H / "followup_config.yaml").read_text())
W, T, D = C["weather"], C["thresholds"], C["datasets"]
TZ = ZoneInfo(W["local_timezone"])
RAW = H / "data/raw"; RUN = H / "results/run_2026-11-13"
RUN_RAW = RUN / "raw"; RUN_MANIFEST = RUN / "manifest.jsonl"
YEARS = (2024, 2025); OOS_BASE, OOS_YEAR = 2024, 2025


def sha(b): return hashlib.sha256(b).hexdigest()


def token():
    for line in (ROOT / ".env").read_text().splitlines():
        if line.startswith("SODA_APP_TOKEN="):
            return line.split("=", 1)[1].strip().strip('"').strip("'")
    return None


def save_raw(name, body, url, params, rows):
    RUN_RAW.mkdir(parents=True, exist_ok=True)
    path = RUN_RAW / name
    assert not path.exists(), f"refusing to overwrite {path}"
    path.write_bytes(body)
    entry = {"file": str(path.relative_to(H)), "url": url, "parameters": params,
             "retrieved_utc": datetime.now(timezone.utc).isoformat(), "row_count": rows, "sha256": sha(body)}
    with RUN_MANIFEST.open("a") as f: f.write(json.dumps(entry) + "\n")


def metadata():
    tok = token(); hdr = {"X-App-Token": tok} if tok else {}
    for key in ("fire", "police"):
        url = f"https://data.sf.gov/api/views/{D[key]}.json"  # portal metadata endpoint (no token in URL)
        r = requests.get(url, headers=hdr, timeout=60); r.raise_for_status()
        cols = r.json().get("columns", [])
        save_raw(f"metadata_{D[key]}.json", r.content, url, {}, len(cols))
        print(key, D[key], "HTTP", r.status_code, "columns", len(cols), "token sent", bool(tok))


def readraw(key):
    item = json.loads((RAW / "manifest.json").read_text())["files"][key]
    body = (H / item["path"]).read_bytes()
    assert sha(body) == item["sha256"], f"checksum mismatch {key}"
    return json.loads(body), item


def pages(prefix):
    m = json.loads((RAW / "manifest.json").read_text())["files"]; out, used, i = [], [], 0
    while f"{prefix}_page_{i}" in m:
        rows, item = readraw(f"{prefix}_page_{i}"); out += rows; used.append(item); i += 1
    assert i, prefix
    return out, used


def effect(actual, flag, keys, base_mask, meas_mask):  # identical to w_analysis.py (V0)
    df = pd.DataFrame({"n": actual, "flag": flag, **keys}); kcols = list(keys)
    base = df[base_mask].groupby(kcols)["n"].mean().rename("exp")
    m = df[meas_mask].join(base, on=kcols)
    w, o = m[m["flag"]], m[~m["flag"]]
    if len(w) == 0 or w["exp"].sum() == 0: return {"units": int(len(w))}
    rw, ro = w["n"].sum() / w["exp"].sum(), o["n"].sum() / o["exp"].sum()
    return {"units": int(len(w)), "actual": int(w["n"].sum()), "expected": round(float(w["exp"].sum()), 1),
            "ratio_weather": round(float(rw), 4), "ratio_other": round(float(ro), 4),
            "effect_pct": round(float((rw / ro - 1) * 100), 2),
            "extra_per_unit": round(float((w["n"].sum() - w["exp"].sum() * ro) / len(w)), 3)}


def judge(full, oos):  # identical to w_analysis.py (V0)
    f, o = full.get("effect_pct"), oos.get("effect_pct")
    if f is None or o is None: return "no stable effect"
    if abs(f) >= T["effect_pct"] and abs(o) >= T["effect_pct"] and np.sign(f) == np.sign(o):
        return "USED (" + ("increase" if f > 0 else "decrease") + ")"
    return "no stable effect"


def rain_class(p):
    rc = T["rain_classes"]
    return np.select([(p > rc["very_light"][0]) & (p < rc["very_light"][1]),
                      (p >= rc["light"][0]) & (p < rc["light"][1]),
                      (p >= rc["moderate"][0]) & (p <= rc["moderate"][1]),  # V0 boundary kept
                      p > rc["heavy"][0]], ["very light", "light", "moderate", "heavy"], "none")


def run():
    OUT = {"test": "P20 rerun", "rule": "|effect|>=5% full 2024-2025 AND same sign |effect|>=5% OOS (baseline 2024, measured 2025); testable >=50 class hours",
           "join": "local call hour [h,h+1) -> UTC -> precipitation labelled h+1 (UTC)", "inputs": []}
    # field check against saved portal metadata
    need = {"fire": ["received_dttm", "unit_sequence_in_call_dispatch", "call_type"],
            "police": ["received_datetime", "agency", "onview_flag"]}
    for key, cols in need.items():
        meta = json.loads((RUN_RAW / f"metadata_{D[key]}.json").read_text())
        names = {c["fieldName"] for c in meta["columns"]}
        missing = [c for c in cols if c not in names]
        OUT.setdefault("field_check", {})[D[key]] = {"required": cols, "missing": missing}
        assert not missing, f"{D[key]} missing fields {missing}"
    # weather (UTC labels)
    wraw, item = readraw("weather/utc_2015_2025"); OUT["inputs"].append(item)
    wx = pd.DataFrame(wraw["hourly"]); wx["utc"] = pd.to_datetime(wx["time"]).dt.tz_localize("UTC")
    precip = wx.set_index("utc")["precipitation"]
    assert precip.index.is_unique
    # local hour grid, drop nonexistent and ambiguous labels
    lgrid = pd.date_range(f"{YEARS[0]}-01-01", f"{YEARS[1]}-12-31 23:00", freq="h")
    loc = lgrid.tz_localize(TZ, ambiguous="NaT", nonexistent="NaT")
    keep = ~loc.isna()
    dropped_labels = [str(t) for t in lgrid[~keep]]
    lgrid, loc = lgrid[keep], loc[keep]
    label = loc.tz_convert("UTC") + pd.Timedelta(hours=1)
    p = precip.reindex(label).to_numpy()
    assert not np.isnan(p).any(), "missing precipitation for some hours"
    g = pd.DataFrame({"precipitation": p, "weather_label_utc": label.astype(str)}, index=lgrid)
    g["rain_class"] = rain_class(g["precipitation"])
    # calls (local wall clock, hourly aggregates)
    series, recon = {}, {}
    for key in ("fire", "police"):
        rows = []
        for y in YEARS:
            r, used = pages(f"soda/{key}_hourly_{y}"); rows += r; OUT["inputs"] += used
            cnt, ci = readraw(f"soda/{key}_hourly_count_{y}"); OUT["inputs"].append(ci)
            recon[f"{key} {y}"] = {"rows_sum": int(sum(int(x["n"]) for x in r)), "server_count": int(cnt[0]["n"])}
        df = pd.DataFrame(rows); df["n"] = df["n"].astype(int)
        df["local"] = pd.to_datetime(df["d"]) + pd.to_timedelta(df["h"].astype(int), unit="h")
        if key == "fire":
            series["fire/EMS all"] = df.groupby("local")["n"].sum()
            for t in ("Electrical Hazard", "Traffic Collision"):
                series[f"fire {t}"] = df[df["call_type"] == t].groupby("local")["n"].sum()
        else:
            series["police"] = df.groupby("local")["n"].sum()
    OUT["reconciliation"] = recon
    OUT["dropped_local_hour_labels"] = dropped_labels
    OUT["calls_dropped_in_those_labels"] = {k: int(s.reindex(pd.DatetimeIndex(dropped_labels), fill_value=0).sum()) for k, s in series.items()}
    OUT["calls_outside_grid"] = {k: int(s[(s.index >= "2024-01-01") & (s.index < "2026-01-01") & ~s.index.isin(g.index) & ~s.index.isin(pd.DatetimeIndex(dropped_labels))].sum()) for k, s in series.items()}
    hours = {c: int((g["rain_class"] == c).sum()) for c in ["very light", "light", "moderate", "heavy"]}
    OUT["class_hours_2024_2025"] = hours
    OUT["class_hours_2025"] = {c: int(((g["rain_class"] == c) & (g.index.year == 2025)).sum()) for c in hours}
    keys = {"wd": g.index.dayofweek, "hr": g.index.hour, "mo": g.index.month}; yr = g.index.year
    allm = np.ones(len(g), bool); OUT["results"] = {}
    for c, n in hours.items():
        if n < T["minimum_hour_units"]:
            OUT["results"][c] = {"too rare to measure": n}; continue
        flag = (g["rain_class"] == c).to_numpy(); res = {}
        for svc, s in series.items():
            a = s.reindex(g.index, fill_value=0).to_numpy()
            full = effect(a, flag, keys, allm, allm)
            oos = effect(a, flag, keys, yr == OOS_BASE, yr == OOS_YEAR)
            res[svc] = {"full": full, "oos": oos, "outcome": judge(full, oos)}
        OUT["results"][c] = res
    OUT["inputs"] = sorted({json.dumps({k: v for k, v in i.items() if k in ("path", "url", "sha256", "row_count")}, sort_keys=True) for i in OUT["inputs"]})
    OUT["inputs"] = [json.loads(x) for x in OUT["inputs"]]
    body = json.dumps(OUT, indent=1, sort_keys=True).encode()
    out = RUN / "p20_rerun.json"; out.write_bytes(body)
    g.to_csv(RUN / "p20_rerun_hour_classes.csv", index_label="local_hour")
    print("sha256", sha(body)); print(json.dumps({"class_hours": hours, "results": {c: (r if "too rare to measure" in r else {s: [v["full"].get("effect_pct"), v["oos"].get("effect_pct"), v["outcome"]] for s, v in r.items()}) for c, r in OUT["results"].items()}, "recon": recon, "dropped": OUT["calls_dropped_in_those_labels"], "outside": OUT["calls_outside_grid"]}, indent=1))


if __name__ == "__main__":
    {"metadata": metadata, "run": run}[sys.argv[1]]()
