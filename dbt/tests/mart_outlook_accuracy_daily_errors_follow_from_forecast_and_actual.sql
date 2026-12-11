-- Errors and percentages follow from forecast and actual; percentages are null exactly when
-- the actual is 0 or missing. Passes with 0 rows.
{%- set tol = var('decimal_comparison_tolerance') %}
select department, issue_date, forecast_date
from {{ ref('mart_outlook_accuracy_daily') }}
where error_calls is distinct from forecast_calls - actual_calls
   or abs_error_calls is distinct from abs(forecast_calls - actual_calls)
   or legacy_error_calls is distinct from legacy_forecast_calls - actual_calls
   or legacy_abs_error_calls is distinct from abs(legacy_forecast_calls - actual_calls)
   or (error_pct is null) <> (actual_calls is null or actual_calls = 0)
   or (abs_error_pct is null) <> (actual_calls is null or actual_calls = 0)
   or abs(error_pct - 100 * error_calls / nullif(actual_calls, 0)) > {{ tol }}
   or abs(abs_error_pct - 100 * abs_error_calls / nullif(actual_calls, 0)) > {{ tol }}
   or abs(legacy_error_pct - 100 * legacy_error_calls / nullif(actual_calls, 0)) > {{ tol }}
   or abs(legacy_abs_error_pct - 100 * legacy_abs_error_calls / nullif(actual_calls, 0)) > {{ tol }}
