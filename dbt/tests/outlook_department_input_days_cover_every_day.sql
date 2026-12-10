-- Every department has exactly one row per local day of dim_time from the first day up to
-- its last complete day (the day before its newest local day with a demand call in the Gold
-- facts), and no other rows. Returns missing, unexpected and repeated days; passes with 0 rows.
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
    select distinct l.department, t.date_local
    from last_day l
    join {{ ref('dim_time') }} t on t.date_local <= l.last_complete_date
),
actual as (
    select department, date_local, count(*) as n_rows
    from {{ ref('outlook_department_input_days') }}
    group by 1, 2
)
select coalesce(e.department, a.department) as department,
       coalesce(e.date_local, a.date_local) as date_local,
       case when a.department is null then 'missing'
            when e.department is null then 'unexpected'
            else 'repeated' end            as problem
from expected e
full outer join actual a on a.department = e.department and a.date_local = e.date_local
where a.department is null or e.department is null or a.n_rows > 1
