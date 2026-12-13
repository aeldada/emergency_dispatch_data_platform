-- adjusted_forecast_calls equals the sum of the snapshot's hourly adjusted values of the
-- forecast day, and is null exactly when any hour has none; weather_adjusted_hours counts
-- the hours with a weather effect. Passes with 0 rows.
with history as (
    select department, issue_date, forecast_date,
           case when count(adjusted_expected_calls) = count(*)
                then sum(adjusted_expected_calls) end                     as adjusted_forecast_calls,
           case when count(adjusted_expected_calls) = count(*)
                then count(weather_effect_pct) end                        as weather_adjusted_hours
    from {{ ref('outlook_forecast_history') }}
    group by 1, 2, 3
)

select a.department, a.issue_date, a.forecast_date
from {{ ref('mart_outlook_accuracy_daily') }} as a
join history as h using (department, issue_date, forecast_date)
where (a.adjusted_forecast_calls is null) <> (h.adjusted_forecast_calls is null)
   or abs(a.adjusted_forecast_calls - h.adjusted_forecast_calls) > {{ var('decimal_comparison_tolerance') }}
   or a.weather_adjusted_hours is distinct from h.weather_adjusted_hours
