-- Demand calls per local year and service. The current year is still incomplete.
-- Area 'Citywide' = all areas.
select year, service_name, sum(demand_calls) as calls
from marts.mart_demand_hourly
where department = {{department}}
  and (area = {{area}} or {{area}} = 'Citywide')
group by year, service_name
order by year, service_name
