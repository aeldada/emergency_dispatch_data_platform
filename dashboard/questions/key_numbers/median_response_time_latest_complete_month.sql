-- Citywide median call-to-arrival time of the department's latest complete month, in minutes,
-- with the month as a label (e.g. November 2026).
with latest_month as (
    select max(period_start) as period_start
    from marts.mart_response_time
    where level = 'month_citywide_all'
      and department = {{department}}
      and is_period_complete
)
select
    to_char(r.period_start, 'FMMonth YYYY')               as month,
    round(r.c2a_median_s / 60.0, 1)                       as median_minutes
from marts.mart_response_time r
join latest_month m on m.period_start = r.period_start
where r.level = 'month_citywide_all'
  and r.department = {{department}}
