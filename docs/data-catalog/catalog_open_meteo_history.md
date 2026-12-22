# Data catalog: Open-Meteo weather history (Historical Weather API)

Snapshot of the source as measured on 2026-11-13 (weather response retrieved 2026-11-10).

Labels: **measured**, **documented** (with link), **not tested**.

## Overview

| Item | Value | Label |
|---|---|---|
| Publisher | Open-Meteo (open-meteo.com); reanalysis data from ECMWF / Copernicus (ERA5, ERA5-Land, ECMWF IFS) | documented (https://open-meteo.com/en/docs/historical-weather-api) |
| Link | https://archive-api.open-meteo.com/v1/archive | documented |
| Licence / terms | API data under Attribution 4.0 International (CC BY 4.0); free API for non-commercial use only, "Less than 10'000 API calls per day, 5'000 per hour and 600 per minute"; link "Weather data by Open-Meteo.com" required | documented (terms, licence pages) |
| Update frequency | ERA5 / ERA5-Land: "Daily with 5 days delay"; ECMWF IFS: "Every 6 hours with no delay". Which model the default request uses for this point: **not tested** | documented |
| Row count today | Not applicable: the API computes rows on request. This project's raw response: 96,480 hourly rows, 2014-12-31T00:00 to 2026-01-01T23:00 UTC | measured |
| History start | ERA5 "from 1940", ERA5-Land "from 1950", ECMWF IFS "from 2017" | documented |
| Hours in the measured period (local time 2023-01-01 to 2025-12-31) | 26,304 | measured |
| Request | {"latitude": 37.7749, "longitude": -122.4194, "timezone": "GMT", "start_date": "2014-12-31", "end_date": "2026-01-01", "hourly": "precipitation,temperature_2m,wind_speed_10m,wind_gusts_10m"} | measured |
| Response header | {"latitude": 37.785587, "longitude": -122.40964, "generationtime_ms": 153.48756313323975, "utc_offset_seconds": 0, "timezone": "GMT", "timezone_abbreviation": "GMT", "elevation": 18.0} | measured |

Grid point: requested 37.7749, -122.4194; returned 37.785587, -122.40964, elevation 18.0 m (measured). One point for the whole city.

## Grain

- **One row = one UTC hour at one grid point** (documented: hourly parameters; measured: `utc_offset_seconds` = 0).
- **Unique key: `time`** (UTC).
- Duplicate `time`: 0 in the full response, 0 in the measured period (measured).
- The response is column-oriented (`hourly.time`, `hourly.<variable>` arrays); one row = the values at one index.

## Columns

Null % over the hours of the measured period, 2023-01-01 to 2025-12-31 (measured).

| # | Name | Type in source | Description (documented) | Valid time, unit (documented) | Null % | Example value |
|---|---|---|---|---|---|---|
| 1 | `time` | string (ISO 8601, no offset) | Time stamp of the indicated hour; ISO 8601; with timezone=GMT the time is UTC (utc_offset_seconds = 0) | Instant | 0.00 | 2014-12-31T00:00 |
| 2 | `precipitation` | number (JSON) | Total precipitation (rain, showers, snow) sum of the preceding hour. Data is stored with a 0.1 mm precision | Preceding hour sum, mm | 0.00 | 0.0 |
| 3 | `temperature_2m` | number (JSON) | Air temperature at 2 meters above ground | Instant, °C | 0.00 | 10.3 |
| 4 | `wind_speed_10m` | number (JSON) | Wind speed at 10 meters above ground. Wind speed on 10 meters is the standard level | Instant, km/h | 0.00 | 30.4 |
| 5 | `wind_gusts_10m` | number (JSON) | Gusts at 10 meters above ground of the indicated hour | Instant, km/h (historical API table) | 0.00 | 63.7 |

Units in the response: {"time": "iso8601", "precipitation": "mm", "temperature_2m": "°C", "wind_speed_10m": "km/h", "wind_gusts_10m": "km/h"} (measured).

## Codes

No coded columns: all variables are numeric measurements (measured).

## Sources

- Historical Weather API documentation: https://open-meteo.com/en/docs/historical-weather-api
- Forecast API documentation: https://open-meteo.com/en/docs
- Terms of use: https://open-meteo.com/en/terms
- Licence: https://open-meteo.com/en/licence

