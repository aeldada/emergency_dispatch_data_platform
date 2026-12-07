-- Share of calls with both times present, per month, for both metrics.
select
    period_start      as month,
    c2a_coverage_pct  as call_to_arrival_coverage_pct,
    d2a_coverage_pct  as dispatch_to_arrival_coverage_pct
from marts.mart_response_time
where period_type = 'month'
  and department = {{department}}
  and area = {{area}}
  and service = {{service}}
  and coalesce(priority, 'All') = {{priority}}
  and (is_period_complete or {{include_incomplete_month}} = 'yes')
order by period_start
