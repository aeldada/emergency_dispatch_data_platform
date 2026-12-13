-- Within the forecast lead, the applied effect and its reason are those of
-- weather_effect_department_selection for the department and the hour's classes; a
-- sign-conflict or no-effect combination is therefore never applied. Passes with 0 rows.
{%- set max_lead = var('outlook_weather_max_lead_days') %}
select o.department, o.hour_utc, o.rain_class, o.gust_class,
       o.weather_effect_pct, s.selected_effect_pct, o.weather_selection_reason, s.selection_reason
from {{ ref('mart_outlook_department_hourly') }} o
left join {{ ref('weather_effect_department_selection') }} s
  on s.department = o.department
 and s.rain_class = o.rain_class
 and s.gust_class = o.gust_class
where o.rain_class is not null
  and o.forecast_lead_days <= {{ max_lead }}
  and (s.department is null
       or o.weather_effect_pct is distinct from s.selected_effect_pct
       or o.weather_effect_factor is distinct from s.effect_factor
       or o.weather_selection_reason is distinct from s.selection_reason)
