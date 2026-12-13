-- A weather effect is applied only to hours that are in the forecast download and at most
-- outlook_weather_max_lead_days after the download's local date. Hours outside the download
-- or beyond the lead stay at baseline with the matching reason. Passes with 0 rows.
{%- set max_lead = var('outlook_weather_max_lead_days') %}
select department, hour_utc, forecast_lead_days, rain_class, weather_effect_pct, weather_selection_reason
from {{ ref('mart_outlook_department_hourly') }}
where (rain_class is null
       and (weather_effect_pct is not null or weather_selection_reason <> 'not in forecast'))
   or (rain_class is not null and forecast_lead_days > {{ max_lead }}
       and (weather_effect_pct is not null
            or weather_selection_reason <> 'beyond {{ max_lead }}-day forecast lead'))
