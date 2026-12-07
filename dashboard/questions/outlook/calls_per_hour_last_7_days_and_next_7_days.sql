-- Actual demand calls of the last 7 local days up to the outlook build date, followed by the
-- expected baseline of the next 7 days. Area 'Citywide' = all areas.
with outlook_date as (
    select max(as_of_date) as as_of_date
    from marts.mart_outlook_hourly
),
actual as (
    select d.hour_local, 'Actual' as series, sum(d.demand_calls)::numeric as calls
    from marts.mart_demand_hourly d
    cross join outlook_date o
    where d.date_local > o.as_of_date - 7
      and d.date_local <= o.as_of_date
      and d.department = {{department}}
      and (d.area = {{area}} or {{area}} = 'Citywide')
      [[and d.service_name = {{service}}]]
    group by d.hour_local
),
expected as (
    select hour_local, 'Expected baseline' as series, sum(expected_calls) as calls
    from marts.mart_outlook_hourly
    where department = {{department}}
      and area = {{area}}
      [[and service_name = {{service}}]]
    group by hour_local
)
select hour_local, series, round(calls, 2) as calls
from (select * from actual union all select * from expected) both_series
order by hour_local, series
