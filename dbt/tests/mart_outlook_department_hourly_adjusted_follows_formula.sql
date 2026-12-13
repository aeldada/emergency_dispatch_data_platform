-- adjusted_expected_calls = expected_calls x (1 + weather_effect_pct / 100), and equals
-- expected_calls exactly when no effect applies; weather_value_type says which. Passes with 0 rows.
select department, hour_utc, expected_calls, weather_effect_pct, adjusted_expected_calls, weather_value_type
from {{ ref('mart_outlook_department_hourly') }}
where adjusted_expected_calls is null
   or abs(adjusted_expected_calls - expected_calls * (1 + coalesce(weather_effect_pct, 0) / 100))
      > {{ var('decimal_comparison_tolerance') }}
   or (weather_effect_pct is null and adjusted_expected_calls <> expected_calls)
   or weather_value_type <> case when weather_effect_pct is null then 'baseline' else 'adjusted' end
