-- The whole outlook uses one forecast download, the latest in fct_weather_forecast_hour,
-- and the hour's classes are that download's classes. Passes with 0 rows.
with latest as (
    select max(fetched_at_utc) as fetched_at_utc from {{ ref('fct_weather_forecast_hour') }}
)

select o.department, o.hour_utc, o.forecast_fetched_at_utc, o.rain_class, o.gust_class
from {{ ref('mart_outlook_department_hourly') }} o
cross join latest l
left join {{ ref('fct_weather_forecast_hour') }} f
  on f.fetched_at_utc = l.fetched_at_utc and f.hour_utc = o.hour_utc
where o.forecast_fetched_at_utc is distinct from l.fetched_at_utc
   or o.rain_class is distinct from f.rain_class
   or o.gust_class is distinct from f.gust_class
