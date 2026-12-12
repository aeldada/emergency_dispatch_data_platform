{#
  ops.pipeline_run_row_count: row counts per pipeline run, one row per run x layer x
  source x table x quarantine rule (rule only for layer quarantine).

  Layers and where each count comes from:
    raw_s3        rows the ingest step wrote to S3 in this run     ops.run_log (ingest_*, rows_out)
    bronze_load   rows the loader wrote to Postgres in this run    ops.run_log (load_to_postgres, per source, rows_out)
    bronze_total  rows in the Bronze table after the run           bronze.loaded_files (sum of row_count)
    silver        rows in the Silver table                         count(*)
    marts         rows in the mart, per department                 count(*) by department
    quarantine    rows per source and rule                         count(*) by violation_code
  count_kind: loaded_in_run (raw_s3, bronze_load) or table_total (all others).
  raw_s3 and bronze_load use the latest attempt of their step in this run; they are null
  when this run has no run-log row (a run by hand, run_id 'manual').

  built_in_run: for dbt tables, whether the table was rebuilt successfully in this run,
  from ops.dbt_node_result of the main build (step dbt_build, latest attempt). Null for
  the layers that dbt does not build (raw_s3, bronze_load, bronze_total) and for runs by
  hand (no node results). After a failed build the counts show the table as it stands,
  which may still be the previous run's table: built_in_run says which.

  Runs in its own dbt call after the main build and its result collector (DAG task
  dbt_build), so it can read this run's node results; the main build excludes it.
  Incremental, delete+insert on run_id: a rerun or retry of the same run replaces all its
  rows; other runs are never touched. full_refresh: false keeps the history on
  --full-refresh; on_schema_change: fail stops any silent column change.
#}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='run_id',
    full_refresh=false,
    on_schema_change='fail'
) }}

{%- set run_id = env_var('PIPELINE_RUN_ID', 'manual') -%}
{%- set attempt = env_var('PIPELINE_ATTEMPT', '0') -%}
{%- set tz = var('source_timezone') -%}

{%- set sources = ['fire_ems', 'police', 'weather_history', 'weather_forecast'] -%}
{%- set silver_tables = [
    ('police_call', 'police'),
    ('fire_ems_unit', 'fire_ems'),
    ('fire_ems_call', 'fire_ems'),
    ('weather_history_hour', 'weather_history'),
    ('weather_forecast_hour', 'weather_forecast'),
] -%}
{%- set mart_tables = ['mart_demand_hourly', 'mart_response_time',
                       'mart_outlook_hourly', 'mart_outlook_department_hourly'] -%}
{%- set quarantine_rules = [
    ('police_call_quarantine', 'police', 'S1', 'Call ID is not exactly ' ~ var('id_length') ~ ' digits'),
    ('police_call_quarantine', 'police', 'S11-P1', 'On scene earlier than received'),
    ('police_call_quarantine', 'police', 'S11-P2', 'On scene earlier than dispatched'),
    ('police_call_quarantine', 'police', 'S11-P3', 'Dispatched earlier than received'),
    ('fire_ems_quarantine', 'fire_ems', 'S1', 'Call ID is not exactly ' ~ var('id_length') ~ ' digits'),
    ('fire_ems_quarantine', 'fire_ems', 'S11-P1', 'On scene earlier than received'),
    ('fire_ems_quarantine', 'fire_ems', 'S11-P2', 'On scene earlier than dispatched'),
    ('fire_ems_quarantine', 'fire_ems', 'S11-P3', 'Dispatched earlier than received'),
    ('fire_ems_quarantine', 'fire_ems', 'S11-P4', 'Available again earlier than dispatched'),
] -%}

with this_run_log as (

    -- this run's rows, latest attempt per step and source
    select step, source, rows_out
    from (
        select step, source, rows_out,
               row_number() over (partition by step, source order by attempt desc) as recency
        from {{ source('ops', 'run_log') }}
        where run_id = '{{ run_id }}'
    ) r
    where recency = 1

),

main_build as (

    -- this run's main dbt build, latest attempt: status per model
    select name, status
    from {{ source('ops', 'dbt_node_result') }}
    where run_id = '{{ run_id }}'
      and step = 'dbt_build'
      and resource_type = 'model'
      and attempt = (select max(attempt) from {{ source('ops', 'dbt_node_result') }}
                     where run_id = '{{ run_id }}' and step = 'dbt_build')

),

counts as (

    {%- for src in sources %}
    select 'raw_s3' as layer, '{{ src }}' as source, 's3:raw/{{ src }}' as table_name,
           null::text as rule_code, null::text as rule_description,
           (select rows_out from this_run_log where step = 'ingest_{{ src }}' and source = '{{ src }}') as row_count,
           'loaded_in_run' as count_kind, null::text as dbt_model
    union all
    select 'bronze_load', '{{ src }}', 'bronze.{{ src }}_raw', null, null,
           (select rows_out from this_run_log where step = 'load_to_postgres' and source = '{{ src }}'),
           'loaded_in_run', null
    union all
    select 'bronze_total', '{{ src }}', 'bronze.{{ src }}_raw', null, null,
           (select coalesce(sum(row_count), 0) from {{ source('bronze', 'loaded_files') }} where source = '{{ src }}'),
           'table_total', null
    union all
    {%- endfor %}

    {%- for table, src in silver_tables %}
    select 'silver', '{{ src }}', '{{ ref(table).schema }}.{{ table }}', null, null,
           (select count(*) from {{ ref(table) }}), 'table_total', '{{ table }}'
    union all
    {%- endfor %}

    {%- for table in mart_tables %}
    {%- for department, src in [('Fire/EMS', 'fire_ems'), ('Police', 'police')] %}
    select 'marts', '{{ src }}', '{{ ref(table).schema }}.{{ table }}', null, null,
           (select count(*) from {{ ref(table) }} where department = '{{ department }}'),
           'table_total', '{{ table }}'
    union all
    {%- endfor %}
    {%- endfor %}

    {%- for table, src, code, text in quarantine_rules %}
    select 'quarantine', '{{ src }}', '{{ ref(table).schema }}.{{ table }}', '{{ code }}', '{{ text }}',
           (select count(*) from {{ ref(table) }} where violation_code = '{{ code }}'),
           'table_total', '{{ table }}'
    {{ 'union all' if not loop.last }}
    {%- endfor %}

)

select
    '{{ run_id }}'::text                                        as run_id,
    {{ attempt }}::integer                                      as attempt,
    ((now() at time zone '{{ tz }}')::date)::date               as run_date,
    c.layer::text                                               as layer,
    c.source::text                                              as source,
    c.table_name::text                                          as table_name,
    c.rule_code::text                                           as rule_code,
    c.rule_description::text                                    as rule_description,
    c.row_count::bigint                                         as row_count,
    c.count_kind::text                                          as count_kind,
    case when c.dbt_model is null then null                   -- not built by dbt
         when not exists (select 1 from main_build) then null   -- no node results (run by hand)
         else coalesce(b.status = 'success', false) end         as built_in_run,
    now()::timestamptz                                          as measured_at_utc
from counts as c
left join main_build as b
    on b.name = c.dbt_model
