-- fct_weather_hour takes precipitation from the Silver hour h+1 and gusts, temperature
-- and wind speed from hour h (D-10, D-21), and each class contains its value.
-- Returns the hours that break a rule.
select f.hour_utc, 'values differ from Silver h / h+1' as problem
from {{ ref('fct_weather_hour') }} f
join {{ ref('weather_history_hour') }} this_hour on this_hour.hour_utc = f.hour_utc
join {{ ref('weather_history_hour') }} next_hour on next_hour.hour_utc = f.hour_utc + interval '1 hour'
where f.precipitation_mm   is distinct from next_hour.precipitation_mm
   or f.precipitation_source_hour_utc <> next_hour.hour_utc
   or f.wind_gusts_10m_kmh is distinct from this_hour.wind_gusts_10m_kmh
   or f.temperature_2m_c   is distinct from this_hour.temperature_2m_c
   or f.wind_speed_10m_kmh is distinct from this_hour.wind_speed_10m_kmh
union all
select f.hour_utc, 'rain class does not contain precipitation'
from {{ ref('fct_weather_hour') }} f
join {{ ref('dim_rain_class') }} r on r.rain_class = f.rain_class
where not {{ in_class_range('f.precipitation_mm', 'r.lower_mm', 'r.upper_mm', 'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
union all
select f.hour_utc, 'gust class does not contain gusts'
from {{ ref('fct_weather_hour') }} f
join {{ ref('dim_gust_class') }} g on g.gust_class = f.gust_class
where not {{ in_class_range('f.wind_gusts_10m_kmh', 'g.lower_kmh', 'g.upper_kmh', 'g.lower_is_inclusive', 'g.upper_is_inclusive') }}
