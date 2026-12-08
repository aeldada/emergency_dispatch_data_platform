-- Forecast and history hours use the same class ranges: a precipitation or gust value that
-- occurs in both fct_weather_forecast_hour and fct_weather_hour has the same class in both.
-- Returns the values whose classes differ.
with forecast_rain as (
    select distinct precipitation_mm as value, rain_class as class
    from {{ ref('fct_weather_forecast_hour') }}
),
history_rain as (
    select distinct precipitation_mm as value, rain_class as class
    from {{ ref('fct_weather_hour') }}
),
forecast_gust as (
    select distinct wind_gusts_10m_kmh as value, gust_class as class
    from {{ ref('fct_weather_forecast_hour') }}
),
history_gust as (
    select distinct wind_gusts_10m_kmh as value, gust_class as class
    from {{ ref('fct_weather_hour') }}
)
select 'rain' as factor, f.value, f.class as forecast_class, h.class as history_class
from forecast_rain f
join history_rain h on h.value = f.value
where h.class is distinct from f.class
union all
select 'gust', f.value, f.class, h.class
from forecast_gust f
join history_gust h on h.value = f.value
where h.class is distinct from f.class
