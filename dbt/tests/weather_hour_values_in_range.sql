-- Weather values lie in a plausible range (history and forecast). Out-of-range values
-- fail this test; they are never clipped.
--   precipitation 0-100 mm/h, gusts and wind speed 0-250 km/h, temperature -10-50 °C
-- Returns one row per value outside its range, naming the table, variable, UTC hour and value.
{%- set ranges = [('precipitation_mm', 0, 100), ('wind_gusts_10m_kmh', 0, 250),
                  ('wind_speed_10m_kmh', 0, 250), ('temperature_2m_c', -10, 50)] %}
{%- for model in ['weather_history_hour', 'weather_forecast_hour'] %}
{%- for v, low, high in ranges %}
select '{{ model }}' as table_name, '{{ v }}' as variable, hour_utc, fetched_at_utc,
       {{ v }} as value, {{ low }} as lower_limit, {{ high }} as upper_limit
from {{ ref(model) }}
where {{ v }} < {{ low }} or {{ v }} > {{ high }}
{{ 'union all' if not loop.last }}
{%- endfor %}
{{ 'union all' if not loop.last }}
{%- endfor %}
