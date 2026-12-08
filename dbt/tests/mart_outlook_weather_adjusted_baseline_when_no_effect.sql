-- A row without an effect is a baseline row: value_type baseline, the effect columns empty
-- and adjusted_expected_calls equal to expected_calls. A row with an effect is adjusted.
-- Returns the rows that break this.
select hour_utc, department, service_source_value, area, value_type,
       selected_effect_pct, effect_factor, expected_calls, adjusted_expected_calls
from {{ ref('mart_outlook_weather_adjusted') }}
where (selected_effect_pct is null
       and (value_type <> 'baseline'
            or effect_factor is not null
            or abs(adjusted_expected_calls - expected_calls) > {{ var('decimal_comparison_tolerance') }}))
   or (selected_effect_pct is not null
       and (value_type <> 'adjusted' or effect_factor is null))
