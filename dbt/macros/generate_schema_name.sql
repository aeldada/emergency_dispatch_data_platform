{#
  Schema of a model or seed.

  Target prod: the custom schema name exactly (silver, gold, marts, quarantine, ops),
  without dbt's default "<target_schema>_" prefix.
  Any other target (dev): the target name as a prefix, e.g. dev_silver, dev_gold, so a
  dev build never writes to a production schema.
  Models without a custom schema use the target schema (prod: silver, dev: dev_silver).
  Sources are not affected: they keep their own schema (bronze, ops) and are only read.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- elif target.name == 'prod' -%}
        {{ custom_schema_name | trim }}
    {%- else -%}
        {{ target.name }}_{{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
