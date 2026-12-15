-- The 10 areas with the highest median response time in the department's latest complete
-- month, for the chosen measure. Only areas whose sample is not small are ranked; each label
-- carries the number of calls used.
with latest_month as (
    select max(period_start) as period_start
    from marts.mart_response_time
    where level = 'month_citywide_all'
      and department = {{department}}
      and is_period_complete
),
area_month as (
    select
        r.period_start,
        r.area,
        case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_median_s
             else r.c2a_median_s end        as median_s,
        case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_n_used
             else r.c2a_n_used end          as calls_used,
        case when {{response_time_measure}} = 'dispatch to arrival' then r.d2a_is_small_sample
             else r.c2a_is_small_sample end as is_small_sample
    from marts.mart_response_time r
    join latest_month l on l.period_start = r.period_start
    where r.level = 'month_area_all'
      and r.department = {{department}}
)
select
    area || ' (' || calls_used || ' calls)'  as area_label,
    round(median_s / 60.0, 1)                as median_minutes,
    period_start                             as month
from area_month
where median_s is not null
  and not is_small_sample
order by median_s desc, area
limit 10
