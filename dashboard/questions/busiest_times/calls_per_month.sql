-- Demand calls per local month over the department's 24 latest complete months, all areas
-- and services.
with complete_month as (
    select period_start
    from marts.mart_response_time
    where level = 'month_citywide_all'
      and department = {{department}}
      and is_period_complete
    order by period_start desc
    limit 24
)
select
    c.period_start          as month,
    sum(m.demand_calls)     as calls
from marts.mart_demand_hourly m
join complete_month c
  on c.period_start = make_date(m.year, m.month, 1)
where m.department = {{department}}
  and m.year >= (select extract(year from min(period_start))::integer from complete_month)
group by c.period_start
order by c.period_start
