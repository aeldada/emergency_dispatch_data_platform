-- One row per hour_utc + department + service_source_value + area. Passes with 0 rows.
select hour_utc, department, service_source_value, area, count(*) as rows_found
from {{ ref('mart_outlook_hourly') }}
group by 1, 2, 3, 4
having count(*) > 1
