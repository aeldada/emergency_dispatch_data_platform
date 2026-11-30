-- fire/EMS: priority always NULL and service never missing;
-- police: service always 'All' and priority one of A, B, C, All
select department, level, period_type, period_start, area, service, priority
from {{ ref('mart_response_time') }}
where (department = 'Fire/EMS' and (priority is not null or service is null))
   or (department = 'Police' and (service is distinct from 'All'
                                  or priority is null
                                  or priority not in ('A', 'B', 'C', 'All')))
   or department not in ('Fire/EMS', 'Police')
