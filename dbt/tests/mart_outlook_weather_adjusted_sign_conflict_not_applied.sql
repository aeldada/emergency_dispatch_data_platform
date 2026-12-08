-- A sign conflict without another applicable effect leaves the row at baseline, with the
-- reason recorded, in the selection table and in the adjusted outlook.
-- Returns the rows that break this.
select 'weather_effect_selection' as table_name, service_source_value, rain_class, gust_class,
       selected_effect_pct, has_sign_conflict, selection_reason
from {{ ref('weather_effect_selection') }}
where (selection_reason = 'sign conflict - not applied'
       and (selected_effect_pct is not null or not has_sign_conflict))
   or (has_sign_conflict and selected_effect_pct is null
       and selection_reason <> 'sign conflict - not applied')
union all
select 'mart_outlook_weather_adjusted', service_source_value, rain_class, gust_class,
       selected_effect_pct, has_sign_conflict, selection_reason
from {{ ref('mart_outlook_weather_adjusted') }}
where selection_reason = 'sign conflict - not applied'
  and (selected_effect_pct is not null
       or not has_sign_conflict
       or abs(adjusted_expected_calls - expected_calls) > {{ var('decimal_comparison_tolerance') }})
