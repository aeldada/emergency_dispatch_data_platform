-- Recomputes the left-out days from the Gold facts, independently of mart_demand_hourly and
-- the outlook_window macro: per department, the window days whose total demand calls are
-- below outlook_low_day_share x the median of the same weekday in the window (days without
-- calls count as 0). Every recomputed day must be in outlook_left_out_days with the same
-- day total, every row there must be recomputed, and each department and day appears once.
-- So every left-out day is below the threshold and every other window day is at or above it.
-- Passes with 0 rows.
{%- set weeks = var('outlook_window_weeks') %}
{%- set share = var('outlook_low_day_share') %}
with calls as (
    select department, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
calls_local as (
    select c.department, t.date_local
    from calls c join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
),
window_bounds as (
    select department,
           max(date_local) - 1                         as end_date,
           max(date_local) - 1 - (7 * {{ weeks }} - 1) as start_date
    from calls_local group by 1
),
day_totals as (
    select w.department, d.date_local, count(c.date_local) as calls
    from window_bounds w
    join (select distinct date_local from {{ ref('dim_time') }}) d
      on d.date_local between w.start_date and w.end_date
    left join calls_local c on c.department = w.department and c.date_local = d.date_local
    group by 1, 2
),
weekday_median as (
    select department, extract(isodow from date_local) as weekday_number,
           percentile_cont(0.5) within group (order by calls) as median_calls
    from day_totals group by 1, 2
),
expected as (
    select d.department, d.date_local, d.calls
    from day_totals d
    join weekday_median m on m.department = d.department
                         and m.weekday_number = extract(isodow from d.date_local)
    where d.calls < {{ share }} * m.median_calls
)
select coalesce(e.department, l.department) as department,
       coalesce(e.date_local, l.date_local) as date_local,
       case when l.department is null then 'below the threshold but not left out'
            when e.department is null then 'left out but not below the threshold'
            else 'day total differs' end    as problem
from expected e
full outer join {{ ref('outlook_left_out_days') }} l
  on l.department = e.department and l.date_local = e.date_local
where l.department is null
   or e.department is null
   or l.day_calls <> e.calls
union all
select department, date_local, 'more than one row'
from {{ ref('outlook_left_out_days') }}
group by 1, 2
having count(*) > 1
