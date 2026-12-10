-- Each department has one weekday factor per weekday, for all 7 weekdays, and the 7 factors
-- average to 1. Returns the departments that break this; passes with 0 rows.
with factors as (
    select distinct department, weekday_number, weekday_factor
    from {{ ref('mart_outlook_department_hourly') }}
)
select department, count(*) as n_factors, count(distinct weekday_number) as n_weekdays,
       avg(weekday_factor) as mean_factor
from factors
group by department
having count(*) <> 7
    or count(distinct weekday_number) <> 7
    or count(weekday_factor) <> 7
    or abs(avg(weekday_factor) - 1) > {{ var('decimal_comparison_tolerance') }}
