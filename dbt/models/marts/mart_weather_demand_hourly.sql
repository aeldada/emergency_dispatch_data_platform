-- Calls per hour per service, citywide, with the weather of that hour.
--
-- Hours:   every hour in fct_weather_hour, except the repeated fall-back hour (both UTC hours
--          of the repeated November local hour are left out).
-- Weather: taken unchanged from fct_weather_hour, which joins the precipitation of the next
--          hour and the gusts of the same hour; the class sort orders come from the class dims.
-- Calls:   demand_calls from mart_demand_hourly summed over all areas; an hour without calls
--          is 0. Each service starts at its first hour with demand_calls > 0.

with services as (
    -- each service with the first hour it has a demand call
    select s.department, s.source_value as service_source_value, s.service_name,
           f.first_call_hour_utc
    from {{ ref('dim_service') }} s
    join (
        select department, service_source_value, min(hour_utc) as first_call_hour_utc
        from {{ ref('mart_demand_hourly') }}
        where demand_calls > 0
        group by 1, 2
    ) f on f.department = s.department and f.service_source_value = s.source_value
),

weather_hour as (
    select
        w.hour_utc,
        t.hour_local,
        t.date_local,
        t.year,
        t.month,
        t.weekday_number,
        t.hour_of_day,
        w.precipitation_mm,
        w.rain_class,
        r.sort_order    as rain_class_sort_order,
        w.wind_gusts_10m_kmh,
        w.gust_class,
        g.sort_order    as gust_class_sort_order,
        w.is_within_reload_window
    from {{ ref('fct_weather_hour') }} w
    join {{ ref('dim_time') }} t on t.hour_utc = w.hour_utc
    left join {{ ref('dim_rain_class') }} r on r.rain_class = w.rain_class
    left join {{ ref('dim_gust_class') }} g on g.gust_class = w.gust_class
    where not w.is_repeated_fallback_hour
),

calls as (
    -- citywide demand calls per hour and service
    select hour_utc, department, service_source_value, sum(demand_calls) as demand_calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2, 3
)

select
    w.hour_utc::timestamptz                       as hour_utc,
    w.hour_local::timestamp                       as hour_local,
    w.date_local::date                            as date_local,
    w.year::integer                               as year,
    w.month::integer                              as month,
    w.weekday_number::integer                     as weekday_number,
    w.hour_of_day::integer                        as hour_of_day,
    s.department::text                            as department,
    s.service_source_value::text                  as service_source_value,
    s.service_name::text                          as service_name,
    coalesce(c.demand_calls, 0)::integer          as demand_calls,
    w.precipitation_mm::numeric                   as precipitation_mm,
    w.rain_class::text                            as rain_class,
    w.rain_class_sort_order::integer              as rain_class_sort_order,
    w.wind_gusts_10m_kmh::numeric                 as wind_gusts_10m_kmh,
    w.gust_class::text                            as gust_class,
    w.gust_class_sort_order::integer              as gust_class_sort_order,
    w.is_within_reload_window::boolean            as is_within_reload_window
from weather_hour w
join services s on w.hour_utc >= s.first_call_hour_utc
left join calls c
  on c.hour_utc = w.hour_utc
 and c.department = s.department
 and c.service_source_value = s.service_source_value
