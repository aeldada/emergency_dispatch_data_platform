-- Per department, period (month and year, Citywide, service All, police priority All) and
-- metric: n_excluded_invalid_order equals the calls in the Gold facts whose own two
-- timestamps of that metric are in the wrong order (c2a: on scene before received; d2a:
-- on scene before dispatch), read from the timestamps; police = 911 calls.
{% set tz = var('source_timezone') %}
with calls as (
    select department, received_utc, dispatch_utc, on_scene_utc
    from {{ ref('fct_fire_call') }}
    union all
    select department, received_utc, dispatch_utc, on_scene_utc
    from {{ ref('fct_police_call') }}
    where onview_flag = 'N'
),
f as (
    select c.department, p.period_type, p.period_start,
           count(*) filter (where c.on_scene_utc < c.received_utc) as c2a_broken,
           count(*) filter (where c.on_scene_utc < c.dispatch_utc) as d2a_broken
    from calls c
    cross join lateral (values ('month'::text, date_trunc('month', c.received_utc at time zone '{{ tz }}')::date),
                               ('year'::text,  date_trunc('year',  c.received_utc at time zone '{{ tz }}')::date)) p(period_type, period_start)
    group by 1, 2, 3
),
m as (
    select department, period_type, period_start,
           c2a_n_excluded_invalid_order, d2a_n_excluded_invalid_order
    from {{ ref('mart_response_time') }}
    where area = 'Citywide' and service = 'All'
      and (department = 'Fire/EMS' or priority = 'All')
)
select coalesce(f.department, m.department) as department,
       coalesce(f.period_type, m.period_type) as period_type,
       coalesce(f.period_start, m.period_start) as period_start,
       f.c2a_broken, m.c2a_n_excluded_invalid_order,
       f.d2a_broken, m.d2a_n_excluded_invalid_order
from f
full outer join m using (department, period_type, period_start)
where m.c2a_n_excluded_invalid_order is distinct from f.c2a_broken
   or m.d2a_n_excluded_invalid_order is distinct from f.d2a_broken
