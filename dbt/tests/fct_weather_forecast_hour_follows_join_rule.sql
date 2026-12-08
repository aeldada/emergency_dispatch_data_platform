-- fct_weather_forecast_hour takes precipitation and gusts from the Silver hour h+1 of the
-- same download, has a row for every Silver hour of a download except its last one, and
-- each class contains its value. Returns the rows that break a rule.
select f.fetched_at_utc, f.hour_utc, 'values differ from Silver h+1 of the same download' as problem
from {{ ref('fct_weather_forecast_hour') }} f
left join {{ ref('weather_forecast_hour') }} next_hour
  on next_hour.fetched_at_utc = f.fetched_at_utc
 and next_hour.hour_utc = f.hour_utc + interval '1 hour'
where next_hour.hour_utc is null
   or f.precipitation_mm   is distinct from next_hour.precipitation_mm
   or f.wind_gusts_10m_kmh is distinct from next_hour.wind_gusts_10m_kmh
   or f.precipitation_source_hour_utc <> next_hour.hour_utc
   or f.gust_source_hour_utc <> next_hour.hour_utc
union all
select s.fetched_at_utc, s.hour_utc, 'Silver hour with an h+1 value is missing'
from {{ ref('weather_forecast_hour') }} s
join {{ ref('weather_forecast_hour') }} next_hour
  on next_hour.fetched_at_utc = s.fetched_at_utc
 and next_hour.hour_utc = s.hour_utc + interval '1 hour'
left join {{ ref('fct_weather_forecast_hour') }} f
  on f.fetched_at_utc = s.fetched_at_utc and f.hour_utc = s.hour_utc
where f.hour_utc is null
union all
select f.fetched_at_utc, f.hour_utc, 'rain class does not contain precipitation'
from {{ ref('fct_weather_forecast_hour') }} f
join {{ ref('dim_rain_class') }} r on r.rain_class = f.rain_class
where not {{ in_class_range('f.precipitation_mm', 'r.lower_mm', 'r.upper_mm', 'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
union all
select f.fetched_at_utc, f.hour_utc, 'gust class does not contain gusts'
from {{ ref('fct_weather_forecast_hour') }} f
join {{ ref('dim_gust_class') }} g on g.gust_class = f.gust_class
where not {{ in_class_range('f.wind_gusts_10m_kmh', 'g.lower_kmh', 'g.upper_kmh', 'g.lower_is_inclusive', 'g.upper_is_inclusive') }}
