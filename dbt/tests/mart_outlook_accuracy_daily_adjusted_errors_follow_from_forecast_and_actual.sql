-- The adjusted errors and percentages follow from the adjusted forecast and the actual;
-- is_adjusted_scored = scored and an adjusted value; has_weather_adjustment = at least one
-- adjusted hour. Passes with 0 rows.
{%- set tol = var('decimal_comparison_tolerance') %}
select department, issue_date, forecast_date
from {{ ref('mart_outlook_accuracy_daily') }}
where adjusted_error_calls is distinct from adjusted_forecast_calls - actual_calls
   or adjusted_abs_error_calls is distinct from abs(adjusted_forecast_calls - actual_calls)
   or (adjusted_error_pct is null)
      <> (adjusted_forecast_calls is null or actual_calls is null or actual_calls = 0)
   or abs(adjusted_error_pct - 100 * adjusted_error_calls / nullif(actual_calls, 0)) > {{ tol }}
   or abs(adjusted_abs_error_pct - 100 * adjusted_abs_error_calls / nullif(actual_calls, 0)) > {{ tol }}
   or is_adjusted_scored <> (score_status = 'scored' and adjusted_forecast_calls is not null)
   or has_weather_adjustment is distinct from (weather_adjusted_hours > 0)
