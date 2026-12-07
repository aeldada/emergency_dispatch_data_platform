-- One row per hour_utc + department + service_source_value. Passes with 0 rows.
select hour_utc, department, service_source_value, count(*) as rows_found
from {{ ref('mart_weather_demand_hourly') }}
group by 1, 2, 3
having count(*) > 1
