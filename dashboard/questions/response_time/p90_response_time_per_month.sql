-- 90th percentile (P90) citywide response time per month, in minutes, for the chosen
-- measure, over the department's 24 latest complete months. The measure column names the
-- measure; it is shown as the series name.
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
    r.period_start as month,
    case when {{response_time_measure}} = 'dispatch to arrival' then 'Dispatch to arrival'
         else 'Call to arrival' end as measure,
    round(case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_p90_s
               else r.c2a_p90_s end / 60.0, 1) as p90_minutes
from marts.mart_response_time r
join complete_month c on c.period_start = r.period_start
where r.level = 'month_citywide_all'
  and r.department = {{department}}
order by r.period_start
