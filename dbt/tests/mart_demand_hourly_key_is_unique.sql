-- hour_utc + department + service_source_value + area identifies one row. Returns repeated keys.
select hour_utc, department, service_source_value, area, count(*)
from {{ ref('mart_demand_hourly') }} group by 1,2,3,4 having count(*) > 1
