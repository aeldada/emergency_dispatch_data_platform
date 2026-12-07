-- Weather values and classes are the ones of fct_weather_hour for the same hour.
-- Passes with 0 rows.
select m.hour_utc, m.service_source_value
from {{ ref('mart_weather_demand_hourly') }} m
join {{ ref('fct_weather_hour') }} w on w.hour_utc = m.hour_utc
where m.precipitation_mm is distinct from w.precipitation_mm
   or m.wind_gusts_10m_kmh is distinct from w.wind_gusts_10m_kmh
   or m.rain_class is distinct from w.rain_class
   or m.gust_class is distinct from w.gust_class
   or m.is_within_reload_window is distinct from w.is_within_reload_window
