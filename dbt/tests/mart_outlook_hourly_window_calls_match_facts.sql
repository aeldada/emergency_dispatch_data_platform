-- Recomputes every slot average from the Gold facts and dim_time, independently of
-- mart_demand_hourly, the outlook_window macro and outlook_left_out_days:
--   window     = per department, the outlook_window_weeks weeks up to the day before its
--                newest local day with a demand call (fire/EMS: all calls; police:
--                is_demand_call); later days are not used
--   left out   = window days whose department total is below outlook_low_day_share x the
--                median of the same weekday in the window (days without calls count as 0)
--   average    = demand calls per service x area x hour_of_week in the remaining window
--                hours, divided by those hours from the service's first demand call onward.
-- The mart value times the number of hours must give back the fact count (tolerance for the
-- decimal division). Only slots that occur in the outlook week are compared.
-- Passes with 0 rows.
{%- set weeks = var('outlook_window_weeks') %}
{%- set share = var('outlook_low_day_share') %}
with calls as (
    select department, service_source_value, area, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, service_source_value, area, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
calls_local as (
    select c.department, c.service_source_value, c.area, c.hour_utc, t.date_local
    from calls c join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
),
window_bounds as (
    select department,
           max(date_local) - 1                         as end_date,
           max(date_local) - 1 - (7 * {{ weeks }} - 1) as start_date
    from calls_local group by 1
),
window_days as (
    select w.department, d.date_local
    from window_bounds w
    join (select distinct date_local from {{ ref('dim_time') }}) d
      on d.date_local between w.start_date and w.end_date
),
day_totals as (
    select d.department, d.date_local, count(c.hour_utc) as calls
    from window_days d
    left join calls_local c on c.department = d.department and c.date_local = d.date_local
    group by 1, 2
),
weekday_median as (
    select department, extract(isodow from date_local) as weekday_number,
           percentile_cont(0.5) within group (order by calls) as median_calls
    from day_totals group by 1, 2
),
left_out as (
    select d.department, d.date_local
    from day_totals d
    join weekday_median m on m.department = d.department
                         and m.weekday_number = extract(isodow from d.date_local)
    where d.calls < {{ share }} * m.median_calls
),
window_hours as (
    select w.department, t.hour_utc, t.hour_of_week
    from window_bounds w
    join {{ ref('dim_time') }} t on t.date_local between w.start_date and w.end_date
    where not exists (select 1 from left_out l
                      where l.department = w.department and l.date_local = t.date_local)
),
first_call as (
    select department, service_source_value, min(hour_utc) as first_hour
    from calls group by 1, 2
),
hours as (
    select f.department, f.service_source_value, wh.hour_of_week, count(*) as n_hours
    from first_call f
    join window_hours wh on wh.department = f.department and wh.hour_utc >= f.first_hour
    group by 1, 2, 3
),
fact_calls as (
    select c.department, c.service_source_value, c.area, wh.hour_of_week, count(*) as calls
    from calls c
    join window_hours wh on wh.department = c.department and wh.hour_utc = c.hour_utc
    group by 1, 2, 3, 4
),
mart_slots as (
    select distinct department, service_source_value, area, hour_of_week, expected_calls
    from {{ ref('mart_outlook_hourly') }}
    where area <> 'Citywide'
)
select m.*, h.n_hours, coalesce(f.calls, 0) as fact_calls,
       m.expected_calls * h.n_hours as mart_calls
from mart_slots m
left join hours h using (department, service_source_value, hour_of_week)
left join fact_calls f using (department, service_source_value, area, hour_of_week)
where h.n_hours is null
   or abs(m.expected_calls * h.n_hours - coalesce(f.calls, 0)) > {{ var('decimal_comparison_tolerance') }}
union all
-- a slot must have exactly one value
select department, service_source_value, area, hour_of_week, null, null, count(*), null
from mart_slots
group by 1, 2, 3, 4
having count(*) > 1
