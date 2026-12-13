-- The snapshot of each department's current issue date equals the current
-- mart_outlook_department_hourly row for row: same hours, same expected_calls,
-- expected_day_calls, legacy value, adjusted value, weather effect and forecast download
-- (no difference at all). Lists missing, extra and
-- differing rows. Passes with 0 rows.
with outlook as (
    select department, last_complete_date as issue_date, hour_utc,
           expected_calls, expected_day_calls, legacy_52_week_hour_of_week_mean_calls,
           adjusted_expected_calls, weather_effect_pct, forecast_fetched_at_utc
    from {{ ref('mart_outlook_department_hourly') }}
),

stored as (
    select h.department, h.issue_date, h.hour_utc,
           h.expected_calls, h.expected_day_calls, h.legacy_52_week_hour_of_week_mean_calls,
           h.adjusted_expected_calls, h.weather_effect_pct, h.forecast_fetched_at_utc
    from {{ ref('outlook_forecast_history') }} as h
    where (h.department, h.issue_date) in (select distinct department, issue_date from outlook)
)

select coalesce(o.department, s.department) as department,
       coalesce(o.issue_date, s.issue_date) as issue_date,
       coalesce(o.hour_utc, s.hour_utc)     as hour_utc,
       case when s.hour_utc is null then 'missing in history'
            when o.hour_utc is null then 'extra in history'
            else 'value differs' end        as problem
from outlook as o
full outer join stored as s
    on  s.department = o.department
    and s.issue_date = o.issue_date
    and s.hour_utc   = o.hour_utc
where o.hour_utc is null
   or s.hour_utc is null
   or o.expected_calls is distinct from s.expected_calls
   or o.expected_day_calls is distinct from s.expected_day_calls
   or o.legacy_52_week_hour_of_week_mean_calls is distinct from s.legacy_52_week_hour_of_week_mean_calls
   or o.adjusted_expected_calls is distinct from s.adjusted_expected_calls
   or o.weather_effect_pct is distinct from s.weather_effect_pct
   or o.forecast_fetched_at_utc is distinct from s.forecast_fetched_at_utc
