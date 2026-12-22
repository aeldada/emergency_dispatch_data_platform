# Data catalog: Open-Meteo weather forecast (Forecast API)

Snapshot of the source as measured on 2026-11-13.

Labels: **measured**, **documented** (with link), **not tested**.

## Overview

| Item | Value | Label |
|---|---|---|
| Publisher | Open-Meteo (open-meteo.com); forecasts from national weather services' models (e.g. NOAA GFS, ECMWF IFS, DWD ICON) | documented (https://open-meteo.com/en/docs) |
| Link | https://api.open-meteo.com/v1/forecast | documented |
| Licence / terms | API data under Attribution 4.0 International (CC BY 4.0); free API for non-commercial use only, "Less than 10'000 API calls per day, 5'000 per hour and 600 per minute"; link "Weather data by Open-Meteo.com" required | documented |
| Update frequency | Per model, e.g. NOAA GFS "Every hour", ECMWF IFS "Every 6 hours", DWD ICON "Every 3 hours". Model chosen for this point by the default request: **not tested** | documented |
| Row count today | 168 hourly rows (2026-11-13T00:00 to 2026-11-19T23:00 UTC) and 7 daily rows for `forecast_days=7` | measured |
| History start | Not applicable: each response covers today + 6 days. Past forecasts are not kept by this endpoint | documented |
| Request | {"latitude": 37.7749, "longitude": -122.4194, "timezone": "GMT", "forecast_days": 7, "hourly": "precipitation,temperature_2m,wind_gusts_10m", "daily": "temperature_2m_max,precipitation_sum,wind_gusts_10m_max"} | measured |
| Response header | {"latitude": 37.763283, "longitude": -122.41286, "generationtime_ms": 0.1666545867919922, "utc_offset_seconds": 0, "timezone": "GMT", "timezone_abbreviation": "GMT", "elevation": 18.0} | measured |

Grid point: requested 37.7749, -122.4194; returned 37.763283, -122.41286, elevation 18.0 m (measured). **This differs from the history grid point (37.785587, -122.40964)**: forecast and history come from different model grids (measured; effect **not tested**).

## Grain

- **Hourly table: one row = one UTC hour of one forecast response**; key `time` within a response.
- **Daily table: one row = one day**; with `timezone=GMT` the day is a **UTC day**, not a San Francisco day (measured: request timezone GMT; documented: daily = 24-hour aggregation). Daily values in local days need the hourly table.
- Duplicate `time`: hourly 0, daily 0 (measured).

## Columns

Null % over this response (measured). The 2023-2025 measured period used for the other sources does not apply to a forecast.

### Hourly

| # | Name | Type in source | Description (documented) | Valid time, unit (documented) | Null % | Example value |
|---|---|---|---|---|---|---|
| 1 | `time` | string (ISO 8601, no offset) | Time stamp of the indicated hour; ISO 8601; with timezone=GMT the time is UTC (utc_offset_seconds = 0) | Instant | 0.00 | 2026-11-13T00:00 |
| 2 | `precipitation` | number (JSON) | Total precipitation (rain, showers, snow) sum of the preceding hour. Data is stored with a 0.1 mm precision | Preceding hour sum, mm | 0.00 | 0.0 |
| 3 | `temperature_2m` | number (JSON) | Air temperature at 2 meters above ground | Instant, °C | 0.00 | 19.0 |
| 4 | `wind_gusts_10m` | number (JSON) | Gusts at 10 meters above ground as a maximum of the preceding hour | Preceding hour max, km/h (forecast API table) | 0.00 | 40.7 |

### Daily

| # | Name | Type in source | Description (documented) | Valid time, unit (documented) | Null % | Example value |
|---|---|---|---|---|---|---|
| 1 | `time` | string (ISO 8601, no offset) | Time stamp of the indicated hour; ISO 8601; with timezone=GMT the time is UTC (utc_offset_seconds = 0) | Instant | 0.00 | 2026-11-13 |
| 2 | `temperature_2m_max` | number (JSON) | Maximum daily air temperature at 2 meters above ground | Daily, °C | 0.00 | 19.0 |
| 3 | `precipitation_sum` | number (JSON) | Sum of daily precipitation (including rain, showers and snowfall) | Daily, mm | 0.00 | 35.3 |
| 4 | `wind_gusts_10m_max` | number (JSON) | Maximum wind speed and gusts on a day | Daily, km/h | 0.00 | 67.3 |

Units in the response: {"time": "iso8601", "precipitation": "mm", "temperature_2m": "°C", "wind_gusts_10m": "km/h"}, {"time": "iso8601", "temperature_2m_max": "°C", "precipitation_sum": "mm", "wind_gusts_10m_max": "km/h"} (measured).

**Note (documented):** the Forecast API documents `wind_gusts_10m` as "Preceding hour max" ("Gusts at 10 meters above ground as a maximum of the preceding hour"), while the Historical Weather API documents it as "Instant" ("Gusts at 10 meters above ground of the indicated hour").

## Codes

No coded columns (measured).

## Sources

- Historical Weather API documentation: https://open-meteo.com/en/docs/historical-weather-api
- Forecast API documentation: https://open-meteo.com/en/docs
- Terms of use: https://open-meteo.com/en/terms
- Licence: https://open-meteo.com/en/licence

