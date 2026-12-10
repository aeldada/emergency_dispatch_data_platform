-- legacy_52_week_hour_of_week_mean_calls equals, per department and hour of week, the sum
-- over the department's services of the Citywide expected_calls in mart_outlook_hourly.
-- It may be null only when mart_outlook_hourly has no row for that hour of week.
-- Returns the rows that differ; passes with 0 rows.
with live as (
    select department, hour_of_week, sum(expected_calls) as expected_calls
    from (
        select department, service_source_value, hour_of_week, min(expected_calls) as expected_calls
        from {{ ref('mart_outlook_hourly') }}
        where area = 'Citywide'
        group by 1, 2, 3
    ) s
    group by 1, 2
)
select m.department, m.hour_utc, m.hour_of_week,
       m.legacy_52_week_hour_of_week_mean_calls, l.expected_calls as live_expected_calls
from {{ ref('mart_outlook_department_hourly') }} m
left join live l on l.department = m.department and l.hour_of_week = m.hour_of_week
where (l.expected_calls is null and m.legacy_52_week_hour_of_week_mean_calls is not null)
   or (l.expected_calls is not null
       and (m.legacy_52_week_hour_of_week_mean_calls is null
            or abs(m.legacy_52_week_hour_of_week_mean_calls - l.expected_calls)
               > {{ var('decimal_comparison_tolerance') }}))
