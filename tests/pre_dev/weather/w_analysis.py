"""P25, P20, P21, P24, P22 analysis. Writes results/w_analysis.json."""
import json
import numpy as np, pandas as pd
from wcommon import log, load, RESULTS

LA = "America/Los_Angeles"
OUT = {}

# ---------- weather: hourly (UTC -> LA wall clock), daily max ----------
hs = []
for y in range(2015, 2026):
    h = load(f"w_archive_utc_{y}")["hourly"]; hs.append(pd.DataFrame(h))
wh = pd.concat(hs, ignore_index=True).drop_duplicates("time").reset_index(drop=True)
wh["utc"] = pd.to_datetime(wh["time"]).dt.tz_localize("UTC")
wh["local"] = wh["utc"].dt.tz_convert(LA).dt.tz_localize(None)
wh = wh[(wh["local"] >= "2015-01-01") & (wh["local"] < "2026-01-01")]
VARS = ["precipitation", "temperature_2m", "wind_speed_10m", "wind_gusts_10m"]
miss = {v: {"returned": v in wh, "missing_share": float(wh[v].isna().mean())} for v in VARS}
dup = wh["local"].duplicated(keep=False)
n_dup_hours = int(dup.sum()); wh_all_dups = list(wh.loc[dup, 'local'])
wh = wh[~dup].copy()
ds = [pd.DataFrame(load(f"w_archive_{y}")["daily"]) for y in range(2015, 2026)]
wd = pd.concat(ds, ignore_index=True); wd["date"] = pd.to_datetime(wd["time"])
miss["temperature_2m_max (daily)"] = {"returned": True, "missing_share": float(wd["temperature_2m_max"].isna().mean())}
OUT["p25_variables"] = miss
OUT["dst_repeated_local_hours_dropped_from_weather"] = n_dup_hours

p = wh["precipitation"]
wh["rain_class"] = np.select([(p > 0) & (p < 0.254), (p >= 0.254) & (p < 2.54), (p >= 2.54) & (p <= 7.62), p > 7.62],
                             ["very light", "light", "moderate", "heavy"], "none")
wh["gust_adv"] = wh["wind_gusts_10m"] >= 72.4
wh["gust_warn"] = wh["wind_gusts_10m"] >= 93.3
wh["date"] = wh["local"].dt.normalize(); wh["year"] = wh["local"].dt.year; wh["month"] = wh["local"].dt.month
q95 = float(wd["temperature_2m_max"].quantile(0.95))
wd["hot5"] = wd["temperature_2m_max"] >= q95
wd["hot32"] = wd["temperature_2m_max"] >= 32.2
modheavy_days = set(wh.loc[wh["rain_class"].isin(["moderate", "heavy"]), "date"])
adv_days = set(wh.loc[wh["gust_adv"], "date"]); warn_days = set(wh.loc[wh["gust_warn"], "date"])
wd["modheavy_day"] = wd["date"].isin(modheavy_days)
wd["gust_adv_day"] = wd["date"].isin(adv_days); wd["gust_warn_day"] = wd["date"].isin(warn_days)
wd["year"] = wd["date"].dt.year; wd["month"] = wd["date"].dt.month
OUT["hot5_threshold_c"] = round(q95, 2)

def counts(by):
    a = pd.crosstab(wh[by], wh["rain_class"]).reindex(columns=["very light", "light", "moderate", "heavy"], fill_value=0)
    a.columns = [f"{c} rain h" for c in a.columns]
    a["gust>=72.4 h"] = wh.groupby(by)["gust_adv"].sum(); a["gust>=93.3 h"] = wh.groupby(by)["gust_warn"].sum()
    d = wd.groupby(by)[["modheavy_day", "hot5", "hot32", "gust_adv_day", "gust_warn_day"]].sum()
    d.columns = ["mod/heavy rain days", "hot5% days", ">=32.2C days", "gust>=72.4 days", "gust>=93.3 days"]
    return a.join(d).astype(int)
OUT["p25_per_year"] = counts("year").reset_index().to_dict("records")
OUT["p25_per_month"] = counts("month").reset_index().to_dict("records")
def period(y0, y1):
    m = wh["year"].between(y0, y1); md = wd["year"].between(y0, y1)
    r = {f"{c} rain hours": int((wh.loc[m, "rain_class"] == c).sum()) for c in ["very light", "light", "moderate", "heavy"]}
    r.update({"gust>=72.4 hours": int(wh.loc[m, "gust_adv"].sum()), "gust>=93.3 hours": int(wh.loc[m, "gust_warn"].sum()),
              "mod/heavy rain days": int(wd.loc[md, "modheavy_day"].sum()), "hot5% days": int(wd.loc[md, "hot5"].sum()),
              ">=32.2C days": int(wd.loc[md, "hot32"].sum()), "gust>=72.4 days": int(wd.loc[md, "gust_adv_day"].sum()),
              "gust>=93.3 days": int(wd.loc[md, "gust_warn_day"].sum())})
    return r
OUT["p25_period_hourly_2024_2025"] = period(2024, 2025)
OUT["p25_period_daily_2023_2025"] = period(2023, 2025)
OUT["p25_period_oos_2025"] = period(2025, 2025)
OUT["p25_period_all_2015_2025"] = period(2015, 2025)
H, D = OUT["p25_period_hourly_2024_2025"], OUT["p25_period_daily_2023_2025"]
testable = {f"{c} rain": ("testable" if H[f"{c} rain hours"] >= 50 else "too rare to measure") for c in ["very light", "light", "moderate", "heavy"]}
testable["wind advisory gusts (>=72.4)"] = "testable" if H["gust>=72.4 hours"] >= 50 else "too rare to measure"
testable["wind warning gusts (>=93.3)"] = "testable" if H["gust>=93.3 hours"] >= 50 else "too rare to measure"
testable["heat hottest 5%"] = "testable" if D["hot5% days"] >= 10 else "too rare to measure"
testable["heat >=32.2 C"] = "testable" if D[">=32.2C days"] >= 10 else "too rare to measure"
OUT["p25_testable"] = testable
pm = counts("month")
def top_months(col):
    s = pm[col]; tot = s.sum()
    if tot == 0: return "none"
    s = s.sort_values(ascending=False); out, acc = [], 0
    for m, v in s.items():
        if v == 0: break
        out.append(f"{pd.Timestamp(2000, m, 1):%b} {v / tot:.0%}"); acc += v
        if acc / tot >= 0.75: break
    return ", ".join(out)
OUT["p25_main_months"] = {c: top_months(c) for c in pm.columns}

# ---------- calls ----------
def hourly_calls(name, type_=None):
    df = pd.DataFrame(load(name))
    if type_: df = df[df["call_type"] == type_]
    df["local"] = pd.to_datetime(df["d"]) + pd.to_timedelta(df["h"].astype(int), unit="h")
    return df.groupby("local")["n"].sum().astype(int) if len(df) else pd.Series(dtype=int)
SERIES = {"fire/EMS all": hourly_calls("w_fire_hourly"), "police": hourly_calls("w_police_hourly")}
for t in ["Electrical Hazard", "Traffic Collision", "Medical Incident"]:
    SERIES[f"fire {t}"] = hourly_calls("w_fire_hourly_type", t)
grid = wh.set_index("local")
unmatched = {}
for k, s in SERIES.items():
    s = s[(s.index >= "2023-01-01") & (s.index < "2026-01-01")]
    um = s[~s.index.isin(grid.index)]
    unmatched[k] = {"call_hours_without_weather_hour": int(len(um)), "calls_in_them": int(um.sum())}
# calls in the repeated (fall-back) hour also dropped: count them
dup_local = sorted(set(wh_all_dups))
OUT["dst_unmatched"] = unmatched
OUT["dst_repeated_local_hours"] = [str(x) for x in dup_local if "2023" <= str(x)[:4] <= "2025"]

def effect(actual, flag, keys, base_mask, meas_mask):
    df = pd.DataFrame({"n": actual, "flag": flag, **keys})
    kcols = list(keys)
    base = df[base_mask].groupby(kcols)["n"].mean().rename("exp")
    m = df[meas_mask].join(base, on=kcols)
    w, o = m[m["flag"]], m[~m["flag"]]
    if len(w) == 0 or w["exp"].sum() == 0: return {"units": int(len(w))}
    rw, ro = w["n"].sum() / w["exp"].sum(), o["n"].sum() / o["exp"].sum()
    return {"units": int(len(w)), "actual": int(w["n"].sum()), "expected": round(float(w["exp"].sum()), 1),
            "ratio_weather": round(float(rw), 4), "ratio_other": round(float(ro), 4),
            "effect_pct": round(float((rw / ro - 1) * 100), 2),
            "extra_per_unit": round(float((w["n"].sum() - w["exp"].sum() * ro) / len(w)), 3)}

def judge(full, oos):
    f, o = full.get("effect_pct"), oos.get("effect_pct")
    if f is None or o is None: return "no stable effect"
    if abs(f) >= 5 and abs(o) >= 5 and np.sign(f) == np.sign(o): return "USED (" + ("increase" if f > 0 else "decrease") + ")"
    return "no stable effect"

def hourly_test(flag_col_fn, services):
    g = grid[(grid.index >= "2024-01-01") & (grid.index < "2026-01-01")].copy()
    flag = flag_col_fn(g)
    keys = {"wd": g.index.dayofweek, "hr": g.index.hour, "mo": g.index.month}
    yr = g.index.year
    res = {}
    for svc in services:
        a = SERIES[svc].reindex(g.index, fill_value=0).values
        full = effect(a, flag.values, keys, np.ones(len(g), bool), np.ones(len(g), bool))
        oos = effect(a, flag.values, keys, yr == 2024, yr == 2025)
        res[svc] = {"full": full, "oos": oos, "outcome": judge(full, oos)}
    return res

def daily_series(svc):
    s = SERIES[svc]; s = s[(s.index >= "2023-01-01") & (s.index < "2026-01-01")]
    return s.groupby(s.index.normalize()).sum()

def daily_test(flag_dates, services):
    idx = pd.date_range("2023-01-01", "2025-12-31", freq="D")
    flag = idx.isin(pd.DatetimeIndex(sorted(flag_dates)))
    keys = {"wd": idx.dayofweek, "mo": idx.month}
    res = {}
    for svc in services:
        a = daily_series(svc).reindex(idx, fill_value=0).values
        full = effect(a, flag, keys, np.ones(len(idx), bool), np.ones(len(idx), bool))
        oos = effect(a, flag, keys, idx.year <= 2024, idx.year == 2025)
        res[svc] = {"full": full, "oos": oos, "outcome": judge(full, oos)}
    return res

# P20
P20_SVC = ["fire/EMS all", "fire Electrical Hazard", "fire Traffic Collision", "police"]
OUT["p20"] = {}
for c in ["very light", "light", "moderate", "heavy"]:
    if testable[f"{c} rain"] == "testable":
        OUT["p20"][c] = hourly_test(lambda g, c=c: g["rain_class"] == c, P20_SVC)
    else:
        OUT["p20"][c] = {"too rare to measure": H[f"{c} rain hours"]}
log("P20 done: " + ", ".join(f"{c}: " + ("; ".join(f"{s} {v['full'].get('effect_pct')}%/{v['oos'].get('effect_pct')}% {v['outcome']}" for s, v in r.items()) if "too rare to measure" not in r else f"too rare ({r['too rare to measure']} h)") for c, r in OUT["p20"].items()))

# P21
P21_SVC = ["fire/EMS all", "fire Electrical Hazard", "police"]
OUT["p21"] = {}
for lvl, col, key in [("advisory (>=72.4)", "gust_adv", "wind advisory gusts (>=72.4)"), ("warning (>=93.3)", "gust_warn", "wind warning gusts (>=93.3)")]:
    if testable[key] == "testable": OUT["p21"][lvl] = hourly_test(lambda g, col=col: g[col], P21_SVC)
    else: OUT["p21"][lvl] = {"too rare to measure": H[f"gust>={lvl.split('>=')[1].rstrip(')')} hours"]}
log(f"P21 done: {json.dumps({k: (v if 'too rare to measure' in v else {s: x['outcome'] for s, x in v.items()}) for k, v in OUT['p21'].items()})}")

# P24
P24_SVC = ["fire/EMS all", "fire Medical Incident", "police"]
OUT["p24"] = {}
for name, col, key in [("hottest 5%", "hot5", "heat hottest 5%"), (">=32.2 C", "hot32", "heat >=32.2 C")]:
    if testable[key] == "testable": OUT["p24"][name] = daily_test(set(wd.loc[wd[col], "date"]), P24_SVC)
    else: OUT["p24"][name] = {"too rare to measure": D["hot5% days" if col == "hot5" else ">=32.2C days"]}
log(f"P24 done: {json.dumps({k: (v if 'too rare to measure' in v else {s: [x['full'].get('effect_pct'), x['oos'].get('effect_pct'), x['outcome']] for s, x in v.items()}) for k, v in OUT['p24'].items()})}")

# P22
ev = []
for u in ("CAZ006", "CAC075"):
    for e in load(f"p22_{u}")["events"]: ev.append(e)
ev = pd.DataFrame(ev)
ev["year"] = pd.to_datetime(ev["issue"]).dt.year
ev["key"] = ev["year"].astype(str) + ev["phenomena"] + ev["significance"] + ev["eventid"].astype(str)
ev["ugcs"] = ev.groupby("key")["ugc"].transform(lambda s: ",".join(sorted(set(s))))
ev = ev.drop_duplicates("key")
def days_of(r):
    a = pd.Timestamp(r["issue"]).tz_convert(LA).normalize().tz_localize(None)
    b = pd.Timestamp(r["expire"]).tz_convert(LA).normalize().tz_localize(None)
    return list(pd.date_range(a, max(a, b), freq="D"))
ev["days"] = ev.apply(days_of, axis=1)
lo, hi = pd.Timestamp("2023-01-01"), pd.Timestamp("2025-12-31")
ev["days"] = ev["days"].apply(lambda ds: [d for d in ds if lo <= d <= hi])
ev = ev[ev["days"].str.len() > 0]
types = []
DAILY_SVC = ["fire/EMS all", "police"]
OUT["p22"] = {"by_type": [], "effects": {}}
for (nm, ph, sg), g in ev.groupby(["name", "phenomena", "significance"]):
    days = sorted(set(d for ds in g["days"] for d in ds))
    row = {"event": nm, "code": f"{ph}.{sg}", "events": int(len(g)), "days": len(days), "ugcs": ",".join(sorted(set(",".join(g["ugcs"]).split(","))))}
    OUT["p22"]["by_type"].append(row)
    if len(days) >= 10:
        OUT["p22"]["effects"][f"{nm} ({ph}.{sg})"] = {"days": len(days), **daily_test(days, DAILY_SVC)}
wa = ev[ev["significance"].isin(["W", "Y"])]
wa_days = sorted(set(d for ds in wa["days"] for d in ds))
OUT["p22"]["any_warning_or_advisory"] = {"events": int(len(wa)), "days": len(wa_days), **(daily_test(wa_days, DAILY_SVC) if len(wa_days) >= 10 else {})}
allx = sorted(set(d for ds in ev["days"] for d in ds))
wdays = pd.DataFrame({"d": pd.DatetimeIndex(wa_days)})
OUT["p22"]["wa_days_per_month"] = wdays.groupby(wdays["d"].dt.month).size().to_dict()
OUT["p22"]["wa_days_per_year"] = wdays.groupby(wdays["d"].dt.year).size().to_dict()
log(f"P22 done: {len(ev)} deduplicated events of {ev['name'].nunique()} types on {len(allx)} local days in 2023-2025; W/Y days {len(wa_days)}")

(RESULTS / "w_analysis.json").write_text(json.dumps(OUT, indent=1, default=str))
log("Analysis results written to results/w_analysis.json")
