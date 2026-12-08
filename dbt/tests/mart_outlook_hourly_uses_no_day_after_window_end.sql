-- No day after the window end is used: the window ends before the department's newest
-- (still filling) day and before the first outlook day, and no left-out day lies outside
-- the window. The values themselves are recomputed from the window days only in
-- mart_outlook_hourly_window_calls_match_facts. Passes with 0 rows.
with calls as (
    select department, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
newest as (
    select c.department, max(t.date_local) as newest_date
    from calls c join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
    group by 1
),
mart_window as (
    select department, min(window_start_date) as window_start_date,
           max(window_end_date) as window_end_date, min(date_local) as first_outlook_date
    from {{ ref('mart_outlook_hourly') }}
    group by 1
)
select w.department, 'window end not before the newest day' as problem, w.window_end_date as day
from mart_window w join newest n on n.department = w.department
where w.window_end_date >= n.newest_date
union all
select department, 'window end not before the first outlook day', window_end_date
from mart_window
where window_end_date >= first_outlook_date
union all
select l.department, 'left-out day outside the window', l.date_local
from {{ ref('outlook_left_out_days') }} l
join mart_window w on w.department = l.department
where l.date_local > w.window_end_date
   or l.date_local < w.window_start_date
