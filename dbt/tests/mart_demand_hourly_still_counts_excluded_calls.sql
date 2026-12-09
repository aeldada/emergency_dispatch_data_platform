-- Calls excluded from the response times stay in the call counts (fire/EMS: demand_calls,
-- police: calls_911, as mart_response_time counts all fire/EMS calls and police 911 calls):
-- 1. per department and local month, mart_demand_hourly and mart_response_time n_total
--    (Citywide, all) both equal every call in the facts, wrong-order calls included;
-- 2. every demand-mart key (hour, department, service, area) holding a call with a
--    wrong-order response-time pair counts all the facts' calls of that key.
{% set tz = var('source_timezone') %}
with facts as (
    select hour_utc, department, service_source_value, area, received_utc,
           coalesce(on_scene_utc < received_utc or on_scene_utc < dispatch_utc, false) as is_broken_pair
    from {{ ref('fct_fire_call') }}
    union all
    select hour_utc, department, service_source_value, area, received_utc,
           coalesce(on_scene_utc < received_utc or on_scene_utc < dispatch_utc, false)
    from {{ ref('fct_police_call') }}
    where onview_flag = 'N'
),
demand as (
    select hour_utc, department, service_source_value, area,
           case when department = 'Police' then calls_911 else demand_calls end as calls
    from {{ ref('mart_demand_hourly') }}
),
facts_month as (
    select department, date_trunc('month', received_utc at time zone '{{ tz }}')::date as period_start,
           count(*) as calls
    from facts
    group by 1, 2
),
demand_month as (
    select department, date_trunc('month', hour_utc at time zone '{{ tz }}')::date as period_start,
           sum(calls) as calls
    from demand
    group by 1, 2
),
response_month as (
    select department, period_start, n_total as calls
    from {{ ref('mart_response_time') }}
    where level = 'month_citywide_all' and (department = 'Fire/EMS' or priority = 'All')
),
broken_keys as (
    select hour_utc, department, service_source_value, area, count(*) as calls
    from facts
    group by 1, 2, 3, 4
    having bool_or(is_broken_pair)
)
select 'month total' as check_name, coalesce(f.department, d.department, r.department) as department,
       coalesce(f.period_start, d.period_start, r.period_start)::text as key,
       f.calls as facts_calls, d.calls as demand_calls, r.calls as response_time_n_total
from facts_month f
full outer join demand_month d using (department, period_start)
full outer join response_month r using (department, period_start)
where f.calls is distinct from d.calls or f.calls is distinct from r.calls
union all
select 'key with a wrong-order call', b.department,
       b.hour_utc::text || ' ' || b.service_source_value || ' ' || coalesce(b.area, '-'),
       b.calls, d.calls, null
from broken_keys b
left join demand d
  on d.hour_utc = b.hour_utc and d.department = b.department
 and d.service_source_value = b.service_source_value and d.area is not distinct from b.area
where d.calls is distinct from b.calls
