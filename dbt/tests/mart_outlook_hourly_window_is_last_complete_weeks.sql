-- On every row: the window ends at the department's last complete day (the day before its
-- newest local day with a demand call in the Gold facts), holds exactly
-- outlook_window_weeks whole weeks, and as_of_date is today's San Francisco date.
-- Passes with 0 rows.
{%- set weeks = var('outlook_window_weeks') %}
with today as (
    select (now() at time zone '{{ var("source_timezone") }}')::date as d
),
calls as (
    select department, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
newest as (
    select c.department, max(t.date_local) as newest_date
    from calls c join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
    group by 1
)
select distinct m.department, m.as_of_date, m.window_start_date, m.window_end_date,
       m.window_weeks, n.newest_date
from {{ ref('mart_outlook_hourly') }} m
cross join today
left join newest n on n.department = m.department
where n.newest_date is null
   or m.window_end_date <> n.newest_date - 1
   or m.window_start_date <> m.window_end_date - (7 * {{ weeks }} - 1)
   or m.window_weeks <> {{ weeks }}
   or m.as_of_date <> today.d
