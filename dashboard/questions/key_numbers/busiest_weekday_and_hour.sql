-- The weekday and local hour with the most demand calls on average over the department's 12
-- latest complete months, all areas and services. Average = total calls in the slot divided
-- by the number of days of that weekday in the period (each slot occurs once per such day).
with latest_month as (
    select max(period_start) as period_start
    from marts.mart_response_time
    where level = 'month_citywide_all'
      and department = {{department}}
      and is_period_complete
),
period as (
    select (period_start - interval '11 months')::date as first_day,
           (period_start + interval '1 month')::date  as day_after
    from latest_month
),
demand as (
    select m.date_local, m.weekday, m.weekday_number, m.hour_of_day, m.demand_calls
    from marts.mart_demand_hourly m
    cross join period p
    where m.department = {{department}}
      and m.date_local >= p.first_day
      and m.date_local < p.day_after
),
days_per_weekday as (
    select weekday_number, count(distinct date_local) as days
    from demand
    group by weekday_number
),
slot as (
    select d.weekday, d.weekday_number, d.hour_of_day,
           sum(d.demand_calls)::numeric / w.days as average_calls
    from demand d
    join days_per_weekday w on w.weekday_number = d.weekday_number
    group by d.weekday, d.weekday_number, d.hour_of_day, w.days
)
select
    left(weekday, 3) || ' ' || lpad(hour_of_day::text, 2, '0') || ':00'   as busiest_weekday_and_hour,
    round(average_calls, 1)                                             as average_calls
from slot
order by average_calls desc, weekday_number, hour_of_day
limit 1
