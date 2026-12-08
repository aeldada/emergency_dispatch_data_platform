-- fetched_at_utc + hour_utc identifies a row. Returns the repeated keys.
select fetched_at_utc, hour_utc, count(*) as n_rows
from {{ ref('fct_weather_forecast_hour') }}
group by 1, 2
having count(*) > 1
