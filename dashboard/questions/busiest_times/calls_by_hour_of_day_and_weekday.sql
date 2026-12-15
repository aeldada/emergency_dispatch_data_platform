-- Average demand calls per local hour of day (rows) and weekday (columns) over the
-- department's 12 latest complete months, all areas and services: total calls in the slot
-- divided by the number of days of that weekday in the period, as for the busiest hour.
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
    select m.date_local, m.weekday_number, m.hour_of_day, m.demand_calls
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
    select d.weekday_number, d.hour_of_day, sum(d.demand_calls)::numeric / w.days as average_calls
    from demand d
    join days_per_weekday w on w.weekday_number = d.weekday_number
    group by d.weekday_number, d.hour_of_day, w.days
)
select
    hour_of_day,
    round(max(average_calls) filter (where weekday_number = 1), 1) as monday,
    round(max(average_calls) filter (where weekday_number = 2), 1) as tuesday,
    round(max(average_calls) filter (where weekday_number = 3), 1) as wednesday,
    round(max(average_calls) filter (where weekday_number = 4), 1) as thursday,
    round(max(average_calls) filter (where weekday_number = 5), 1) as friday,
    round(max(average_calls) filter (where weekday_number = 6), 1) as saturday,
    round(max(average_calls) filter (where weekday_number = 7), 1) as sunday
from slot
group by hour_of_day
order by hour_of_day
