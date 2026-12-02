-- No weather value is missing in Silver (history and forecast); values are never filled.
-- Returns one row per missing value, naming the table, the variable and the UTC hour.
{%- set vars = ['precipitation_mm', 'wind_gusts_10m_kmh', 'temperature_2m_c', 'wind_speed_10m_kmh'] %}
{%- for model in ['weather_history_hour', 'weather_forecast_hour'] %}
{%- for v in vars %}
select '{{ model }}' as table_name, '{{ v }}' as variable, hour_utc,
       fetched_at_utc
from {{ ref(model) }}
where {{ v }} is null
{{ 'union all' if not loop.last }}
{%- endfor %}
{{ 'union all' if not loop.last }}
{%- endfor %}
