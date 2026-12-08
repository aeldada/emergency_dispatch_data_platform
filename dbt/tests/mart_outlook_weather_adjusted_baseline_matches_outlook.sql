-- The adjusted outlook has exactly the rows of mart_outlook_hourly, with the same baseline
-- columns. Returns the keys that are missing on either side or whose baseline differs.
select coalesce(a.hour_utc, b.hour_utc)                         as hour_utc,
       coalesce(a.department, b.department)                     as department,
       coalesce(a.service_source_value, b.service_source_value) as service_source_value,
       coalesce(a.area, b.area)                                 as area,
       case when a.hour_utc is null then 'missing in adjusted outlook'
            when b.hour_utc is null then 'not in mart_outlook_hourly'
            else 'baseline columns differ' end                  as problem
from {{ ref('mart_outlook_weather_adjusted') }} a
full outer join {{ ref('mart_outlook_hourly') }} b
  on b.hour_utc = a.hour_utc
 and b.department = a.department
 and b.service_source_value = a.service_source_value
 and b.area = a.area
where a.hour_utc is null
   or b.hour_utc is null
   or abs(a.expected_calls - b.expected_calls) > {{ var('decimal_comparison_tolerance') }}
   or a.hour_local is distinct from b.hour_local
   or a.date_local is distinct from b.date_local
   or a.hour_of_week is distinct from b.hour_of_week
   or a.service_name is distinct from b.service_name
   or a.window_start_date is distinct from b.window_start_date
   or a.window_end_date is distinct from b.window_end_date
   or a.window_weeks is distinct from b.window_weeks
   or a.as_of_date is distinct from b.as_of_date
