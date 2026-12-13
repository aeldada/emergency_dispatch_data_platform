{#
  Adds the three weather columns (adjusted_expected_calls, weather_effect_pct,
  forecast_fetched_at_utc) to ops.outlook_forecast_history (dev: dev_ops) as nullable
  columns. Existing rows keep every value and get null in the new columns. Running it again
  changes nothing (add column if not exists).

  outlook_forecast_history has on_schema_change fail, so a build of the model with these
  columns fails on a target where they do not exist yet. Run per target:
      bin/dbt.sh run-operation add_forecast_history_weather_columns                 # dev
      bin/dbt.sh run-operation add_forecast_history_weather_columns --target prod   # prod
#}
{% macro add_forecast_history_weather_columns() %}
    {%- set relation = load_relation(ref('outlook_forecast_history')) -%}
    {%- if relation is none -%}
        {{ exceptions.raise_compiler_error('outlook_forecast_history not found in the target schema; nothing migrated') }}
    {%- endif -%}
    {%- set sql -%}
        alter table {{ relation }}
            add column if not exists adjusted_expected_calls numeric,
            add column if not exists weather_effect_pct numeric,
            add column if not exists forecast_fetched_at_utc timestamp with time zone
    {%- endset -%}
    {% do run_query(sql) %}
    {% do run_query('commit') %}
    {{ log('Added weather columns (if missing) to ' ~ relation, info=true) }}
{% endmacro %}
