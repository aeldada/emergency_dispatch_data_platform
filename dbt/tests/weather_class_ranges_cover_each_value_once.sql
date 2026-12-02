-- Every value from 0 to 300 in 0.1 steps, plus each class boundary, falls into exactly
-- one rain class (mm/h) and exactly one gust class (km/h). Returns the values that
-- match no class or more than one.
with value_to_check as (
    select round(n / 10.0, 1) as v from generate_series(0, 3000) as n
    union select lower_mm  from {{ ref('dim_rain_class') }}
    union select upper_mm  from {{ ref('dim_rain_class') }} where upper_mm is not null
    union select lower_kmh from {{ ref('dim_gust_class') }}
    union select upper_kmh from {{ ref('dim_gust_class') }} where upper_kmh is not null
),
rain as (
    select v.v, count(r.rain_class) as classes
    from value_to_check v
    left join {{ ref('dim_rain_class') }} r
      on {{ in_class_range('v.v', 'r.lower_mm', 'r.upper_mm', 'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
    group by v.v
),
gust as (
    select v.v, count(g.gust_class) as classes
    from value_to_check v
    left join {{ ref('dim_gust_class') }} g
      on {{ in_class_range('v.v', 'g.lower_kmh', 'g.upper_kmh', 'g.lower_is_inclusive', 'g.upper_is_inclusive') }}
    group by v.v
)
select 'rain' as factor, v, classes from rain where classes <> 1
union all
select 'gust', v, classes from gust where classes <> 1
