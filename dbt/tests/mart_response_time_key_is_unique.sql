-- one row per department, level, period, area, service and priority
select department, level, period_type, period_start, area, service,
       coalesce(priority, '-') as priority, count(*) as n
from {{ ref('mart_response_time') }}
group by 1, 2, 3, 4, 5, 6, 7
having count(*) > 1
