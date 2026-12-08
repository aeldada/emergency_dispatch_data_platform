-- Hours after the last forecast lead day (by outlook day or by lead time) and hours not in
-- the forecast download stay at baseline. Returns the rows that are adjusted anyway.
select hour_utc, department, service_source_value, area,
       forecast_day_number, forecast_lead_days, rain_class, selected_effect_pct, selection_reason
from {{ ref('mart_outlook_weather_adjusted') }}
where (forecast_day_number > {{ var('outlook_weather_max_lead_days') }}
       or forecast_lead_days > {{ var('outlook_weather_max_lead_days') }}
       or rain_class is null)
  and (selected_effect_pct is not null
       or abs(adjusted_expected_calls - expected_calls) > {{ var('decimal_comparison_tolerance') }}
       or selection_reason not in ('not in forecast',
                                   'beyond {{ var("outlook_weather_max_lead_days") }}-day forecast lead'))
