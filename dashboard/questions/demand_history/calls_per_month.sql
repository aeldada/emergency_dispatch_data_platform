-- Demand calls per local month and service. Without a year filter it shows the department's
-- last complete year: the year before the year of its newest data. Area 'Citywide' = all areas.
with last_complete as (
    select (extract(year from max(date_local)) - 1)::integer as year
    from marts.mart_demand_hourly
    where department = {{department}}
)
select
    make_date(m.year, m.month, 1) as month,
    m.service_name,
    sum(m.demand_calls)           as calls
from marts.mart_demand_hourly m
cross join last_complete l
where m.department = {{department}}
  and m.year between coalesce([[{{from_year}},]] l.year) and coalesce([[{{to_year}},]] l.year)
  and (m.area = {{area}} or {{area}} = 'Citywide')
  [[and m.service_name = {{service}}]]
group by 1, 2
order by 1, 2
