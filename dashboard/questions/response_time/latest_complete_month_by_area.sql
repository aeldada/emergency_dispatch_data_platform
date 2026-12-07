-- The department's latest complete month, per area and Citywide: median, P90, calls used,
-- coverage and small-sample flag for both metrics.
with latest_month as (
    select department, max(period_start) as period_start
    from marts.mart_response_time
    where period_type = 'month' and is_period_complete
    group by department
)
select
    r.period_start                     as month,
    r.area,
    r.n_total                          as calls,
    round(r.c2a_median_s / 60.0, 1)    as call_to_arrival_median_minutes,
    round(r.c2a_p90_s / 60.0, 1)       as call_to_arrival_p90_minutes,
    r.c2a_n_used                       as call_to_arrival_calls_used,
    r.c2a_coverage_pct                 as call_to_arrival_coverage_pct,
    r.c2a_is_small_sample              as call_to_arrival_small_sample,
    round(r.d2a_median_s / 60.0, 1)    as dispatch_to_arrival_median_minutes,
    round(r.d2a_p90_s / 60.0, 1)       as dispatch_to_arrival_p90_minutes,
    r.d2a_n_used                       as dispatch_to_arrival_calls_used,
    r.d2a_coverage_pct                 as dispatch_to_arrival_coverage_pct,
    r.d2a_is_small_sample              as dispatch_to_arrival_small_sample
from marts.mart_response_time r
join latest_month l on l.department = r.department and l.period_start = r.period_start
where r.period_type = 'month'
  and r.department = {{department}}
  and r.service = {{service}}
  and coalesce(r.priority, 'All') = {{priority}}
order by r.area = 'Citywide' desc, r.area
