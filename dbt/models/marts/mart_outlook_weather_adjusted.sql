{#
  marts.mart_outlook_weather_adjusted: the baseline outlook (mart_outlook_hourly, copied
  unchanged) with a weather adjustment from the latest forecast download.
  One row per hour x service x area, the same rows as mart_outlook_hourly.

  Forecast: one single download for the whole outlook, the latest in
  fct_weather_forecast_hour. Its rain and gust class of each hour are applied to every
  area (one weather value citywide).
  Effect: from weather_effect_selection for the service and the two classes.
  An effect is applied only when the hour is in the download and the lead time, from the
  download's local date to the hour's local date, is at most var
  outlook_weather_max_lead_days; otherwise the row stays at baseline.
  adjusted_expected_calls = expected_calls x (1 + selected_effect_pct / 100).
#}

{%- set tz = var('source_timezone') -%}
{%- set max_lead = var('outlook_weather_max_lead_days') -%}

with baseline as (
    select * from {{ ref('mart_outlook_hourly') }}
),

latest_download as (
    select max(fetched_at_utc) as fetched_at_utc
    from {{ ref('fct_weather_forecast_hour') }}
),

forecast as (
    select f.hour_utc, f.precipitation_mm, f.wind_gusts_10m_kmh, f.rain_class, f.gust_class
    from {{ ref('fct_weather_forecast_hour') }} f
    join latest_download l on l.fetched_at_utc = f.fetched_at_utc
),

outlook_hour as (
    select
        b.*,
        l.fetched_at_utc                                              as forecast_fetched_at_utc,
        (b.date_local - b.as_of_date)                                 as forecast_day_number,
        (b.date_local - (l.fetched_at_utc at time zone '{{ tz }}')::date)
                                                                      as forecast_lead_days,
        f.precipitation_mm,
        f.wind_gusts_10m_kmh,
        f.rain_class,
        f.gust_class,
        (f.hour_utc is not null)                                      as is_in_forecast
    from baseline b
    cross join latest_download l
    left join forecast f on f.hour_utc = b.hour_utc
),

with_selection as (
    select
        o.*,
        o.is_in_forecast and o.forecast_lead_days <= {{ max_lead }}   as is_within_lead,
        s.selected_effect_pct,
        s.effect_factor,
        s.effect_class,
        s.effect_source_level,
        s.effect_source_name,
        s.effect_value_used,
        s.has_sign_conflict,
        s.selection_reason
    from outlook_hour o
    left join {{ ref('weather_effect_selection') }} s
      on s.department = o.department
     and s.service_source_value = o.service_source_value
     and s.rain_class = o.rain_class
     and s.gust_class = o.gust_class
     and o.is_in_forecast
     and o.forecast_lead_days <= {{ max_lead }}
)

select
    hour_utc::timestamptz                                        as hour_utc,
    hour_local::timestamp                                        as hour_local,
    date_local::date                                             as date_local,
    hour_of_week::integer                                        as hour_of_week,
    department::text                                             as department,
    service_source_value::text                                   as service_source_value,
    service_name::text                                           as service_name,
    area::text                                                   as area,
    expected_calls::numeric                                      as expected_calls,
    window_start_date::date                                      as window_start_date,
    window_end_date::date                                        as window_end_date,
    window_weeks::integer                                        as window_weeks,
    as_of_date::date                                             as as_of_date,
    forecast_fetched_at_utc::timestamptz                         as forecast_fetched_at_utc,
    forecast_day_number::integer                                 as forecast_day_number,
    forecast_lead_days::integer                                  as forecast_lead_days,
    precipitation_mm::numeric                                    as precipitation_mm,
    wind_gusts_10m_kmh::numeric                                  as wind_gusts_10m_kmh,
    rain_class::text                                             as rain_class,
    gust_class::text                                             as gust_class,
    selected_effect_pct::numeric                                 as selected_effect_pct,
    effect_factor::text                                          as effect_factor,
    effect_class::text                                           as effect_class,
    effect_source_level::text                                    as effect_source_level,
    effect_source_name::text                                     as effect_source_name,
    effect_value_used::text                                      as effect_value_used,
    coalesce(has_sign_conflict, false)::boolean                  as has_sign_conflict,
    (case
        when not is_in_forecast then 'not in forecast'
        when not is_within_lead then 'beyond {{ max_lead }}-day forecast lead'
        else selection_reason
    end)::text                                                   as selection_reason,
    (case when selected_effect_pct is null then 'baseline' else 'adjusted' end)::text
                                                                 as value_type,
    (expected_calls * (1 + coalesce(selected_effect_pct, 0) / 100))::numeric
                                                                 as adjusted_expected_calls
from with_selection
