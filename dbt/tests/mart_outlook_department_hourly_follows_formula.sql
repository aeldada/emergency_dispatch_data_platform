-- expected_calls = level_calls_per_day x weekday_factor x holiday_factor x hourly_share and
-- expected_day_calls = level_calls_per_day x weekday_factor x holiday_factor on every row,
-- every part is present, and nothing is negative. Returns the rows that break this.
select department, hour_utc, expected_calls, expected_day_calls, level_calls_per_day,
       weekday_factor, holiday_factor, hourly_share
from {{ ref('mart_outlook_department_hourly') }}
where level_calls_per_day is null or weekday_factor is null or holiday_factor is null
   or hourly_share is null or expected_calls is null or expected_day_calls is null
   or abs(expected_calls
          - level_calls_per_day * weekday_factor * holiday_factor * hourly_share)
      > {{ var('decimal_comparison_tolerance') }}
   or abs(expected_day_calls - level_calls_per_day * weekday_factor * holiday_factor)
      > {{ var('decimal_comparison_tolerance') }}
   or least(expected_calls, expected_day_calls, level_calls_per_day, weekday_factor,
            holiday_factor, hourly_share) < 0
