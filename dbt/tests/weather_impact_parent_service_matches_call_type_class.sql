-- parent_service is the call_type_class service for call_type rows, and empty for
-- department and service rows (G1). Returns the rows that break this.
select i.target_level, i.target_name, i.parent_service, c.service_class as expected_parent_service
from {{ ref('weather_impact') }} i
left join {{ ref('call_type_class') }} c
  on i.target_level = 'call_type' and c.call_type = i.target_name
where (i.target_level = 'call_type' and i.parent_service is distinct from c.service_class)
   or (i.target_level <> 'call_type' and i.parent_service is not null)
