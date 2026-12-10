-- On days in no holiday group the holiday factor is exactly 1 and no occurrence is counted;
-- on holiday days the factor is present and based on at least one past occurrence.
-- Returns the rows that break this; passes with 0 rows.
select department, hour_utc, date_local, holiday_group, holiday_factor, holiday_occurrences_used
from {{ ref('mart_outlook_department_hourly') }}
where (holiday_group is null
       and (holiday_factor is distinct from 1 or holiday_occurrences_used is not null))
   or (holiday_group is not null
       and (holiday_factor is null or coalesce(holiday_occurrences_used, 0) < 1))
