-- every row has at least one call; police demand = 911 + HSOC
select * from {{ ref('mart_demand_hourly') }}
where demand_calls + coalesce(calls_officer_initiated, 0) < 1
   or (department = 'Police' and demand_calls <> calls_911 + calls_hsoc)
