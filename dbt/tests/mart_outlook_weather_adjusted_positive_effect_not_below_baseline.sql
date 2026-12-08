-- With a positive effect the adjusted value is at least the baseline.
-- Returns the rows below the baseline by more than the tolerance.
select hour_utc, department, service_source_value, area,
       expected_calls, selected_effect_pct, adjusted_expected_calls
from {{ ref('mart_outlook_weather_adjusted') }}
where selected_effect_pct > 0
  and adjusted_expected_calls < expected_calls - {{ var('decimal_comparison_tolerance') }}
