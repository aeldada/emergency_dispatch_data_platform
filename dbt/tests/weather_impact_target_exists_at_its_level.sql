-- Every seed weather_impact target exists at its level (G1): department in dim_service,
-- service (service_name) in dim_service, call_type in the seed call_type_class.
-- Returns the targets that do not.
select i.target_level, i.target_name
from {{ ref('weather_impact') }} i
where not case i.target_level
    when 'department' then exists (select 1 from {{ ref('dim_service') }} s where s.department = i.target_name)
    when 'service'    then exists (select 1 from {{ ref('dim_service') }} s where s.service_name = i.target_name)
    when 'call_type'  then exists (select 1 from {{ ref('call_type_class') }} c where c.call_type = i.target_name)
    else false
end
