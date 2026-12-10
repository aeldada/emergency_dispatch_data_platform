-- The hourly shares of each department and weekday in the outlook are present and sum to 1
-- over the 24 local hours of day. A weekday may show only 23 hours when its outlook date is
-- a 23-hour clock-change day (the skipped hour has no row); its sum is then not checked.
-- Returns the departments and weekdays that break this; passes with 0 rows.
with shares as (
    select distinct department, weekday_number, hour_of_day, hourly_share
    from {{ ref('mart_outlook_department_hourly') }}
),
day_hours as (
    select department, weekday_number, count(*) as n_day_hours
    from {{ ref('mart_outlook_department_hourly') }}
    group by 1, 2
),
per_weekday as (
    select department, weekday_number, count(*) as n_hours_of_day, sum(hourly_share) as share_sum,
           count(*) filter (where hourly_share is null) as n_missing
    from shares
    group by 1, 2
)
select p.*, d.n_day_hours
from per_weekday p
join day_hours d using (department, weekday_number)
where p.n_missing > 0
   or (p.n_hours_of_day = 24 and abs(p.share_sum - 1) > {{ var('decimal_comparison_tolerance') }})
   or (p.n_hours_of_day <> 24 and not (p.n_hours_of_day = 23 and d.n_day_hours = 23))
