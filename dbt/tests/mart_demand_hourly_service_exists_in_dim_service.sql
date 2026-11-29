-- Every mart row finds its service in dim_service (two-column key). Returns unmatched rows.
select m.* from {{ ref('mart_demand_hourly') }} m
left join {{ ref('dim_service') }} s on s.department = m.department and s.source_value = m.service_source_value
where s.source_value is null
