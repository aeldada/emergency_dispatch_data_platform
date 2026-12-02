{#
  gold.fct_weather_hour — one row per call hour (hour_utc, from dim_time) that has its
  weather values: from dim_time's first hour (local midnight 2015-01-01 = 08:00 UTC)
  up to the latest Silver history hour minus one.

  Join rule (D-10, D-21): calls in the hour starting at h get
    precipitation from the value labelled h+1 (Open-Meteo precipitation is the sum over
    the PRECEDING hour, so label h+1 covers [h, h+1));
    gusts, temperature and wind speed from the value labelled h (instantaneous values).
  Classes by range join on dim_rain_class / dim_gust_class (no thresholds in this SQL).
  The repeated November local hour is kept and flagged exactly as dim_time does
  (both UTC hours, is_repeated_fallback_hour = true); analyses skip it.
#}

with call_hour as (
    select hour_utc, hour_local, is_repeated_fallback_hour
    from {{ ref('dim_time') }}
),

weather as (
    select hour_utc, precipitation_mm, wind_gusts_10m_kmh, temperature_2m_c,
           wind_speed_10m_kmh, is_within_reload_window
    from {{ ref('weather_history_hour') }}
),

joined as (
    select
        c.hour_utc,
        c.hour_local,
        c.is_repeated_fallback_hour,
        next_hour.precipitation_mm,
        next_hour.hour_utc                                   as precipitation_source_hour_utc,
        this_hour.wind_gusts_10m_kmh,
        this_hour.temperature_2m_c,
        this_hour.wind_speed_10m_kmh,
        (this_hour.is_within_reload_window or next_hour.is_within_reload_window)
                                                             as is_within_reload_window
    from call_hour c
    join weather this_hour on this_hour.hour_utc = c.hour_utc
    join weather next_hour on next_hour.hour_utc = c.hour_utc + interval '1 hour'
)

select
    j.hour_utc::timestamptz                          as hour_utc,
    j.hour_local::timestamp                          as hour_local,
    j.precipitation_mm::numeric                      as precipitation_mm,
    j.precipitation_source_hour_utc::timestamptz     as precipitation_source_hour_utc,
    j.wind_gusts_10m_kmh::numeric                    as wind_gusts_10m_kmh,
    j.temperature_2m_c::numeric                      as temperature_2m_c,
    j.wind_speed_10m_kmh::numeric                    as wind_speed_10m_kmh,
    r.rain_class::text                               as rain_class,
    g.gust_class::text                               as gust_class,
    j.is_repeated_fallback_hour::boolean             as is_repeated_fallback_hour,
    j.is_within_reload_window::boolean               as is_within_reload_window
from joined j
left join {{ ref('dim_rain_class') }} r
  on {{ in_class_range('j.precipitation_mm', 'r.lower_mm', 'r.upper_mm',
                       'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
left join {{ ref('dim_gust_class') }} g
  on {{ in_class_range('j.wind_gusts_10m_kmh', 'g.lower_kmh', 'g.upper_kmh',
                       'g.lower_is_inclusive', 'g.upper_is_inclusive') }}
