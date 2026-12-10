-- Per department, the outlook holds every dim_time hour of the outlook_horizon_days local
-- days after its last complete day (the day before its newest local day with a demand call
-- in the Gold facts) and no other hour; that is 168 hours, or 167 / 169 with a clock change.
-- Returns missing and unexpected hours, and departments whose hour count is outside
-- 167-169 or whose last_complete_date differs. Passes with 0 rows.
{%- set horizon = var('outlook_horizon_days') %}
with calls as (
    select department, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
last_day as (
    select c.department, max(t.date_local) - 1 as last_complete_date
    from calls c
    join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
    group by 1
),
expected as (
    select l.department, t.hour_utc
    from last_day l
    join {{ ref('dim_time') }} t
      on t.date_local between l.last_complete_date + 1 and l.last_complete_date + {{ horizon }}
),
actual as (
    select department, hour_utc from {{ ref('mart_outlook_department_hourly') }}
)
select coalesce(e.department, a.department) as department,
       coalesce(e.hour_utc, a.hour_utc)     as hour_utc,
       case when a.department is null then 'missing hour' else 'unexpected hour' end as problem,
       null::bigint as n_hours
from expected e
full outer join actual a on a.department = e.department and a.hour_utc = e.hour_utc
where a.department is null or e.department is null
union all
select m.department, null, 'hour count outside 167-169 or last complete day differs', count(*)
from {{ ref('mart_outlook_department_hourly') }} m
join last_day l on l.department = m.department
group by m.department
having count(*) not between {{ 24 * horizon - 1 }} and {{ 24 * horizon + 1 }}
    or bool_or(m.last_complete_date <> l.last_complete_date)
    or min(m.date_local) <> min(l.last_complete_date) + 1
    or max(m.date_local) <> min(l.last_complete_date) + {{ horizon }}
