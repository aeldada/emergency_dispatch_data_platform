-- One row per hour_utc + department. Passes with 0 rows.
select hour_utc, department, count(*) as rows_found
from {{ ref('mart_outlook_department_hourly') }}
group by 1, 2
having count(*) > 1
