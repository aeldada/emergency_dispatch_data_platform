-- Every service x (42 areas + Citywide) x every outlook hour has exactly one row, and
-- nothing else is present. Outlook hours = local dates today + 1 … today + horizon,
-- today = the San Francisco date now. Returns missing and unexpected rows; passes with 0 rows.
with today as (
    select (now() at time zone '{{ var("source_timezone") }}')::date as d
),
expected as (
    select t.hour_utc, s.department, s.source_value as service_source_value, a.area
    from {{ ref('dim_time') }} t
    cross join today
    cross join {{ ref('dim_service') }} s
    cross join (select area from {{ ref('dim_area') }} union all select 'Citywide') a
    where t.date_local between today.d + 1 and today.d + {{ var('outlook_horizon_days') }}
),
actual as (
    select hour_utc, department, service_source_value, area
    from {{ ref('mart_outlook_hourly') }}
)
select 'missing' as problem, * from (select * from expected except select * from actual) m
union all
select 'unexpected', * from (select * from actual except select * from expected) u
