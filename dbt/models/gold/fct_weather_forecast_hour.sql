{#
  gold.fct_weather_forecast_hour: one row per forecast download and call hour, with the
  forecast precipitation and gusts and their rain and gust classes.
  Key: fetched_at_utc + hour_utc. Every download is kept.

  Join rule: calls in the hour starting at h get precipitation and gusts from the value
  labelled h+1 of the same download. In the forecast both are values over the preceding
  hour (precipitation sum, gust maximum), so label h+1 covers [h, h+1). The last hour of
  each download has no h+1 value and is left out.
  Classes by range join on dim_rain_class and dim_gust_class, the same ranges as the
  history hours in fct_weather_hour.
#}

{%- set tz = var('source_timezone') -%}

with forecast as (
    select fetched_at_utc, hour_utc, precipitation_mm, wind_gusts_10m_kmh, run_id
    from {{ ref('weather_forecast_hour') }}
),

joined as (
    select
        this_hour.fetched_at_utc,
        this_hour.hour_utc,
        next_hour.precipitation_mm,
        next_hour.wind_gusts_10m_kmh,
        next_hour.hour_utc                                   as source_hour_utc,
        this_hour.run_id
    from forecast this_hour
    join forecast next_hour
      on next_hour.fetched_at_utc = this_hour.fetched_at_utc
     and next_hour.hour_utc = this_hour.hour_utc + interval '1 hour'
)

select
    j.fetched_at_utc::timestamptz                            as fetched_at_utc,
    (j.fetched_at_utc at time zone '{{ tz }}')::date         as fetch_date_local,
    j.hour_utc::timestamptz                                  as hour_utc,
    (j.hour_utc at time zone '{{ tz }}')::timestamp          as hour_local,
    (j.hour_utc at time zone '{{ tz }}')::date               as date_local,
    j.precipitation_mm::numeric                              as precipitation_mm,
    j.source_hour_utc::timestamptz                           as precipitation_source_hour_utc,
    j.wind_gusts_10m_kmh::numeric                            as wind_gusts_10m_kmh,
    j.source_hour_utc::timestamptz                           as gust_source_hour_utc,
    r.rain_class::text                                       as rain_class,
    g.gust_class::text                                       as gust_class,
    j.run_id::text                                           as run_id
from joined j
left join {{ ref('dim_rain_class') }} r
  on {{ in_class_range('j.precipitation_mm', 'r.lower_mm', 'r.upper_mm',
                       'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
left join {{ ref('dim_gust_class') }} g
  on {{ in_class_range('j.wind_gusts_10m_kmh', 'g.lower_kmh', 'g.upper_kmh',
                       'g.lower_is_inclusive', 'g.upper_is_inclusive') }}
