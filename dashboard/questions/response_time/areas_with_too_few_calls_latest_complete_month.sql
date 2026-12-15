-- Areas left out of the slowest-areas ranking in the department's latest complete month,
-- for the chosen measure: their sample is small. Listed with the number of calls used.
with latest_month as (
    select max(period_start) as period_start
    from marts.mart_response_time
    where level = 'month_citywide_all'
      and department = {{department}}
      and is_period_complete
)
select
    r.area,
    case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_n_used
         else r.c2a_n_used end                as calls_used,
    'too few calls to rank'                   as note
from marts.mart_response_time r
join latest_month l on l.period_start = r.period_start
where r.level = 'month_area_all'
  and r.department = {{department}}
  and case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_is_small_sample
           else r.c2a_is_small_sample end
order by calls_used, r.area
