-- forecast_calls, legacy_forecast_calls and forecast_hours equal the hourly snapshot rows of
-- the forecast day (legacy null when any hour has no legacy value). Passes with 0 rows.
with history as (
    select department, issue_date, forecast_date,
           count(*)                                                       as hours,
           sum(expected_calls)                                            as forecast_calls,
           case when count(legacy_52_week_hour_of_week_mean_calls) = count(*)
                then sum(legacy_52_week_hour_of_week_mean_calls) end      as legacy_forecast_calls
    from {{ ref('outlook_forecast_history') }}
    group by 1, 2, 3
)

select a.department, a.issue_date, a.forecast_date
from {{ ref('mart_outlook_accuracy_daily') }} as a
join history as h using (department, issue_date, forecast_date)
where a.forecast_hours <> h.hours
   or abs(a.forecast_calls - h.forecast_calls) > {{ var('decimal_comparison_tolerance') }}
   or (a.legacy_forecast_calls is null) <> (h.legacy_forecast_calls is null)
   or abs(a.legacy_forecast_calls - h.legacy_forecast_calls) > {{ var('decimal_comparison_tolerance') }}
