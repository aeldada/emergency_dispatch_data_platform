-- All 9 services in dim_service are in the outlook, and no others.
-- Returns a row on any difference; passes with 0 rows.
with m as (
    select distinct department, service_source_value from {{ ref('mart_outlook_hourly') }}
),
d as (
    select department, source_value as service_source_value from {{ ref('dim_service') }}
),
diff as (
    select 'missing' as problem, * from (select * from d except select * from m) x
    union all
    select 'unexpected', * from (select * from m except select * from d) y
)
select * from diff
union all
select 'service count is not 9', null, count(*)::text from m having count(*) <> 9
