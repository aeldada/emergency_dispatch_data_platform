-- Every service has one row for every weather hour from its first demand call onward,
-- without the repeated fall-back hour. Passes with 0 rows.
with first_call as (
    select department, service_source_value, min(hour_utc) as first_call_hour_utc
    from {{ ref('mart_demand_hourly') }}
    where demand_calls > 0
    group by 1, 2
),
expected as (
    select f.department, f.service_source_value, count(*) as hours
    from first_call f
    join {{ ref('fct_weather_hour') }} w
      on w.hour_utc >= f.first_call_hour_utc and not w.is_repeated_fallback_hour
    group by 1, 2
),
actual as (
    select department, service_source_value, count(*) as hours
    from {{ ref('mart_weather_demand_hourly') }}
    group by 1, 2
)
select coalesce(e.department, a.department) as department,
       coalesce(e.service_source_value, a.service_source_value) as service_source_value,
       e.hours as expected_hours, a.hours as mart_hours
from expected e
full join actual a
  on a.department = e.department and a.service_source_value = e.service_source_value
where e.hours is distinct from a.hours
