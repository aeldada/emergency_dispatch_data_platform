# Pre-development weather tests (P20, P21): scripts kept as history

These are **unchanged copies** of the scripts that produced the decided weather
effects (decision D-19). They are kept for traceability (owner decision G2c,
2026-12-01). They are **not** part of the pipeline, Airflow or CI, and pytest does not
collect them (no `test_*.py` names).

Copied from `Testing/pre_dev_tests/` on 2026-12-01; content byte-identical (checked with `cmp`).

| File | Role | What it measured |
|---|---|---|
| `p20_rerun.py` | **P20** rain intensity classes, rerun 2026-11-13 (valid P20 result) | Hourly fire/EMS (all calls), Electrical Hazard, Traffic Collision and police call volumes in rain classes very light / light / moderate / heavy, 2024-2025. Corrected join: calls in local hour [h, h+1) get the precipitation labelled h+1 (UTC). |
| `w_analysis.py` | **P21** wind gusts at official levels (V0, run 2026-11-06), also P22, P24, P25 | P21: hourly fire/EMS, Electrical Hazard and police volumes in hours with gusts >= 72.4 km/h (advisory, **incl. warning hours**: 68 h) and >= 93.3 km/h (warning: 3 h, too rare). Its P20 part (V0) is superseded by `p20_rerun.py` (join error). |
| `wcommon.py` | helper | Logging to `results/weather-tests-log.md`; reads `NWS_USER_AGENT` from an env file at run time (generic default otherwise). |
| `common.py` | helper | Logging, SODA token handling (reads `SODA_APP_TOKEN` from an env file at run time; never printed), GET with retries. |
| `followup_config.yaml` | configuration read by `p20_rerun.py` | Thresholds (rain classes, gust levels, >= 50 class hours, 5 % effect), dataset IDs, Open-Meteo point. Copied by owner decision D3 (2026-12-01). |

## Method (both tests)
- Local hours 2024-01-01 00:00 to 2025-12-31 23:00; the repeated November local hour is dropped.
- Fire/EMS counts are **calls** (`unit_sequence_in_call_dispatch = 1`); police = all `agency = 'Police'` calls.
- Baseline = mean calls per weekday + hour + month; zero-call hours included.
- Effect = (actual / expected in class hours) / (actual / expected in other hours) - 1.
- Full = baseline and measurement 2024-2025; out of sample = baseline 2024, measured 2025.
- Rule (fixed before the run): used if |full| >= 5 % AND the out-of-sample effect has the same sign and |oos| >= 5 %; a class needs >= 50 hours in 2024-2025.

## Inputs, and why the scripts do not run from this repo
- Input = the raw download of **2026-11-10** (SODA hourly aggregates and the Open-Meteo
  history, `data/raw/manifest.json` with SHA-256 per file) plus, for P21, the files of
  `w_fetch.py` (2026-11-06). **These files are not in the repo** (no data or raw files are committed).
- The scripts use paths relative to their original folder (`data/`, `results/`,
  `followup_config.yaml`, an `.env` two folders up) and pandas/numpy, which are not
  project dependencies.
- Evidence of the published results: `Testing/pre_dev_tests/results/P20_P28_RESULTS.md`
  (P20 rerun output SHA-256 `c2778fa8…`, reproducible over two runs).

## How they map to the pipeline
- Seed `dbt/seeds/weather_impact.csv`, column `source_test`: `P20` rows come from
  `p20_rerun.py`, `P21` rows from `w_analysis.py` (only "used" outcomes; values typed from D-19).
- The reproducible version is the dbt model `marts.weather_effect_comparison` (G2b): the same
  method on pipeline data (Gold call facts + `gold.fct_weather_hour`). P21's ">= 72.4 km/h
  incl. warning" is expressed by `weather_impact.includes_higher_classes` (D1). It is a
  report only and never changes the seed or `marts.mart_weather_impact`.

## Secrets
No secret values in these files (checked 2026-12-01): tokens and the NWS User-Agent are
read from an env file at run time; the only literal is the generic User-Agent
`SFEmergencyResponseMonitor/0.1 (bootcamp capstone)`.
