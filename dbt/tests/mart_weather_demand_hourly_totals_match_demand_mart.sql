-- Per service, the demand calls equal mart_demand_hourly over the same hours (weather hours
-- without the repeated fall-back hour). Passes with 0 rows.
with weather_hours as (
    select hour_utc
    from {{ ref('fct_weather_hour') }}
    where not is_repeated_fallback_hour
),
expected as (
    select d.department, d.service_source_value, sum(d.demand_calls) as calls
    from {{ ref('mart_demand_hourly') }} d
    join weather_hours w on w.hour_utc = d.hour_utc
    group by 1, 2
),
actual as (
    select department, service_source_value, sum(demand_calls) as calls
    from {{ ref('mart_weather_demand_hourly') }}
    group by 1, 2
)
select coalesce(e.department, a.department) as department,
       coalesce(e.service_source_value, a.service_source_value) as service_source_value,
       e.calls as expected_calls, a.calls as mart_calls
from expected e
full join actual a
  on a.department = e.department and a.service_source_value = e.service_source_value
where e.calls is distinct from a.calls
  and coalesce(e.calls, 0) + coalesce(a.calls, 0) > 0
