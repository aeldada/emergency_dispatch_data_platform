-- One row per service x rain class x gust class: every combination of dim_service,
-- dim_rain_class and dim_gust_class, each once. Returns the missing or repeated keys.
with expected as (
    select s.department, s.source_value as service_source_value, r.rain_class, g.gust_class
    from {{ ref('dim_service') }} s
    cross join {{ ref('dim_rain_class') }} r
    cross join {{ ref('dim_gust_class') }} g
),
actual as (
    select department, service_source_value, rain_class, gust_class, count(*) as n_rows
    from {{ ref('weather_effect_selection') }}
    group by 1, 2, 3, 4
)
select coalesce(e.department, a.department) as department,
       coalesce(e.service_source_value, a.service_source_value) as service_source_value,
       coalesce(e.rain_class, a.rain_class) as rain_class,
       coalesce(e.gust_class, a.gust_class) as gust_class,
       a.n_rows
from expected e
full outer join actual a
  on a.department = e.department
 and a.service_source_value = e.service_source_value
 and a.rain_class = e.rain_class
 and a.gust_class = e.gust_class
where e.department is null or a.department is null or a.n_rows <> 1
