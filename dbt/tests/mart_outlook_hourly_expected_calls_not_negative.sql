-- expected_calls is present and never negative. Passes with 0 rows.
select hour_utc, department, service_source_value, area, expected_calls
from {{ ref('mart_outlook_hourly') }}
where expected_calls is null or expected_calls < 0
