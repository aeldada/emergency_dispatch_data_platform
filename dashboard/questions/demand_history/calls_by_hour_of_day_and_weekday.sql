-- Total demand calls per local hour of day (rows) and weekday (columns). Without a year filter
-- it shows the department's last complete year: the year before the year of its newest data.
-- Area 'Citywide' = all areas.
with last_complete as (
    select (extract(year from max(date_local)) - 1)::integer as year
    from marts.mart_demand_hourly
    where department = {{department}}
)
select
    m.hour_of_day,
    sum(m.demand_calls) filter (where m.weekday_number = 1) as monday,
    sum(m.demand_calls) filter (where m.weekday_number = 2) as tuesday,
    sum(m.demand_calls) filter (where m.weekday_number = 3) as wednesday,
    sum(m.demand_calls) filter (where m.weekday_number = 4) as thursday,
    sum(m.demand_calls) filter (where m.weekday_number = 5) as friday,
    sum(m.demand_calls) filter (where m.weekday_number = 6) as saturday,
    sum(m.demand_calls) filter (where m.weekday_number = 7) as sunday
from marts.mart_demand_hourly m
cross join last_complete l
where m.department = {{department}}
  and m.year between coalesce([[{{from_year}},]] l.year) and coalesce([[{{to_year}},]] l.year)
  and (m.area = {{area}} or {{area}} = 'Citywide')
  [[and m.service_name = {{service}}]]
group by m.hour_of_day
order by m.hour_of_day
