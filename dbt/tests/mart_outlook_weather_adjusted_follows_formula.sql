-- adjusted_expected_calls = expected_calls x (1 + selected_effect_pct / 100) on every row,
-- with no effect counting as 0. Returns the rows that differ by more than the tolerance.
select hour_utc, department, service_source_value, area,
       expected_calls, selected_effect_pct, adjusted_expected_calls
from {{ ref('mart_outlook_weather_adjusted') }}
where abs(adjusted_expected_calls
          - expected_calls * (1 + coalesce(selected_effect_pct, 0) / 100))
      > {{ var('decimal_comparison_tolerance') }}
