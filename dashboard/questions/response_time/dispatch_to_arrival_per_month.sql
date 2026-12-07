-- Dispatch to arrival per month for one area and one service or police priority: median and P90 in
-- minutes, with the calls used and the small-sample flag. One row per month, because the
-- filters select exactly one level of the mart.
select
    period_start                       as month,
    round(d2a_median_s / 60.0, 1)       as median_minutes,
    round(d2a_p90_s / 60.0, 1)          as p90_minutes,
    d2a_n_used                          as calls_used,
    d2a_is_small_sample                 as small_sample
from marts.mart_response_time
where period_type = 'month'
  and department = {{department}}
  and area = {{area}}
  and service = {{service}}
  and coalesce(priority, 'All') = {{priority}}
  and (is_period_complete or {{include_incomplete_month}} = 'yes')
order by period_start
