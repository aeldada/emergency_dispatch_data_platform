-- weather_effect_department_selection has exactly one row per department x rain class x
-- gust class of dim_service, dim_rain_class and dim_gust_class (2 x 5 x 3 = 30 rows today).
-- Lists missing, extra and duplicate combinations. Passes with 0 rows.
with expected as (
    select d.department, r.rain_class, g.gust_class
    from (select distinct department from {{ ref('dim_service') }}) d
    cross join {{ ref('dim_rain_class') }} r
    cross join {{ ref('dim_gust_class') }} g
),

actual as (
    select department, rain_class, gust_class, count(*) as n_rows
    from {{ ref('weather_effect_department_selection') }}
    group by 1, 2, 3
)

select coalesce(e.department, a.department) as department,
       coalesce(e.rain_class, a.rain_class) as rain_class,
       coalesce(e.gust_class, a.gust_class) as gust_class,
       case when a.department is null then 'missing'
            when e.department is null then 'extra'
            else 'duplicate' end            as problem
from expected e
full outer join actual a using (department, rain_class, gust_class)
where a.department is null or e.department is null or a.n_rows > 1
