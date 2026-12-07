-- Class hours in local years 2024-2025 equal the recomputed class hours of
-- weather_effect_comparison, so both use the same hours and the same weather join.
-- A class measured with all higher classes counts the hours of those classes too.
-- Passes with 0 rows.
with hours as (
    select distinct hour_utc, year, rain_class, rain_class_sort_order,
           gust_class, gust_class_sort_order
    from {{ ref('mart_weather_demand_hourly') }}
    where year in (2024, 2025)
),
class_order as (
    select 'rain' as factor, rain_class as class, sort_order from {{ ref('dim_rain_class') }}
    union all
    select 'gust', gust_class, sort_order from {{ ref('dim_gust_class') }}
),
comparison as (
    select distinct c.factor, c.class, c.includes_higher_classes,
           c.recomputed_class_hours_2024_2025, o.sort_order
    from {{ ref('weather_effect_comparison') }} c
    join class_order o on o.factor = c.factor and o.class = c.class
),
counted as (
    select c.factor, c.class, c.recomputed_class_hours_2024_2025,
           count(h.hour_utc) as mart_class_hours
    from comparison c
    left join hours h
      on case c.factor
             when 'rain' then h.rain_class_sort_order
             else h.gust_class_sort_order
         end = c.sort_order
      or (c.includes_higher_classes
          and case c.factor
                  when 'rain' then h.rain_class_sort_order
                  else h.gust_class_sort_order
              end > c.sort_order)
    group by 1, 2, 3
)
select factor, class, recomputed_class_hours_2024_2025, mart_class_hours
from counted
where mart_class_hours <> recomputed_class_hours_2024_2025
