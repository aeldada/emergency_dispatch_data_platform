-- silver.weather_forecast_hour has one row per download and target hour.
-- Returns each fetched_at_utc + hour_utc that occurs more than once.
select fetched_at_utc, hour_utc, count(*) as rows_found
from {{ ref('weather_forecast_hour') }}
group by fetched_at_utc, hour_utc
having count(*) > 1
