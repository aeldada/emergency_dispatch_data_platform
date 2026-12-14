{#
  police_call_incremental — incremental build of police_call: same columns, same rows.

  First run or --full-refresh: reads all of Bronze, exactly like police_call.
  The pre-hook text is rendered when the hook runs, so source(), var() and this inside it
  resolve to the real relations (in config() itself they would resolve while parsing).
  Incremental run:
    1. pre-hook, in the same transaction as the insert, only when is_incremental():
       - watermark = latest bronze_loaded_at in this table, read once, before anything is deleted
       - new rows = Bronze rows with loaded_at > watermark - police_incremental_lookback_hours (default 24)
       - affected keys = every distinct cad_number in the new rows, plus every cad_number in this table
         whose source_file is among the new rows' files; no filter on id format, received date or
         version, so a call whose newest version drops out of Silver is still affected and is deleted below
       - the second part handles a reloaded file: the Bronze loader deletes a file's rows before loading
         its new version, so a call whose row was in the earlier version may have lost that row; it is
         re-ranked over its remaining Bronze rows and leaves this table when none is left
       - the keys go to a temporary table dropped at commit; those keys are deleted from this table
    2. the model SQL reads all Bronze versions (old and new) of the affected keys and applies the
       police_call rules to them; invalid ids and calls before silver_start_date are dropped there
    3. delete+insert on cad_number inserts the result

  The watermark only moves with rows that win and stay in this table. Newer Bronze rows that lose
  the ranking, have an invalid id or belong to a call received before silver_start_date do not
  move it, so they are read again on every run until a later winning row moves the watermark past them.
  The lookback also re-reads rows of a Bronze load that commits after a run has read the watermark
  but carries an earlier loaded_at.

  A call that is not in this table cannot be found through a reloaded file: if a reload removes the
  newest version of such a call (e.g. received before silver_start_date) and an older valid version
  remains in Bronze, police_call shows the call and this table does not until the next full refresh.

  Two Bronze rows of one cad_number that tie on data_loaded_at, loaded_at and file_row have no
  defined winner, in police_call as well as here.
#}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='cad_number',
    on_schema_change='fail',
    pre_hook={
      "sql": "
        {% if is_incremental() %}
        create temporary table police_call_incremental__affected_keys on commit drop as
        with new_rows as (
            select record->>'cad_number' as cad_number, source_file
            from {{ source('bronze', 'police_raw') }}
            where loaded_at > (
                    select coalesce(max(bronze_loaded_at), '-infinity'::timestamptz)
                    from {{ this }}
                  ) - interval '{{ var('police_incremental_lookback_hours', 24) }} hours'
        )
        select cad_number from new_rows
        union
        select t.cad_number
        from {{ this }} t
        where t.source_file in (select source_file from new_rows);

        delete from {{ this }}
        where cad_number in (select cad_number from pg_temp.police_call_incremental__affected_keys);
        {% endif %}
      ",
      "transaction": true
    }
) }}

{%- set tz = var('source_timezone') -%}
{%- set ts_cols = ['received_datetime', 'entry_datetime', 'dispatch_datetime',
                   'enroute_datetime', 'onscene_datetime', 'close_datetime'] -%}

with bronze as (

    select record, source_file, file_row, loaded_at
    from {{ source('bronze', 'police_raw') }}
    {% if is_incremental() %}
    -- every Bronze version of the affected calls, old and new
    where record->>'cad_number' in (select cad_number from pg_temp.police_call_incremental__affected_keys)
    {% endif %}

),

-- from here on: the same SQL as police_call.sql

valid_id as (

    select *
    from bronze
    where record->>'cad_number' ~ {{ "'^[0-9]{" ~ var('id_length') ~ "}$'" }}

),

newest_version as (

    select *
    from (
        select
            valid_id.*,
            row_number() over (
                partition by record->>'cad_number'
                order by (record->>'data_loaded_at')::timestamp desc,
                         loaded_at desc,
                         file_row desc
            ) as version_rank
        from valid_id
    ) ranked
    where version_rank = 1

),

in_period as (

    select *
    from newest_version
    where (record->>'received_datetime')::timestamp >= '{{ var("silver_start_date") }}'::date

),

typed as (

    select
        record->>'cad_number'                                   as cad_number,
        record->>'dup_cad_number'                               as dup_cad_number,
        record->>'agency'                                       as agency,
        record->>'onview_flag'                                  as onview_flag,
        record->>'call_type_original'                           as call_type_original,
        record->>'call_type_original_desc'                      as call_type_original_desc,
        record->>'call_type_final'                              as call_type_final,
        record->>'call_type_final_desc'                         as call_type_final_desc,
        record->>'priority_original'                            as priority_original,
        record->>'priority_final'                               as priority_final_raw,
        record->>'disposition'                                  as disposition,
        (record->>'sensitive_call')::boolean                    as sensitive_call,
        {%- for c in ts_cols %}
        (record->>'{{ c }}')::timestamp                         as {{ c }},
        ((record->>'{{ c }}')::timestamp at time zone '{{ tz }}') as {{ c | replace('_datetime', '') | replace('onscene', 'on_scene') }}_utc,
        {%- endfor %}
        record->>'police_district'                              as police_district,
        record->>'supervisor_district'                          as supervisor_district,
        record->>'analysis_neighborhood'                        as area_raw,
        (record->>'data_as_of')::timestamp                      as data_as_of,
        (record->>'data_loaded_at')::timestamp                  as data_loaded_at,
        record->>'data_updated_at'                              as data_updated_at,
        record->>'source_filename'                              as source_filename,
        source_file,
        file_row,
        loaded_at                                               as bronze_loaded_at

    from in_period

)

select
    cad_number, dup_cad_number, agency, onview_flag,
    call_type_original, call_type_original_desc, call_type_final, call_type_final_desc,
    priority_original,
    case
        when priority_final_raw is null then null
        when priority_final_raw in (
            {%- for p in var('police_priorities') %}'{{ p }}'{{ ',' if not loop.last }}{% endfor -%}
        ) then priority_final_raw
        else 'Other'
    end                                                     as priority_final,
    disposition, sensitive_call,
    {%- for c in ts_cols %}
    {{ c }}, {{ c | replace('_datetime', '') | replace('onscene', 'on_scene') }}_utc,
    {%- endfor %}
    police_district, supervisor_district,
    coalesce(nullif(nullif(trim(area_raw), ''), 'None'), 'Unknown') as area,
    on_scene_utc < received_utc                              as is_on_scene_before_received,
    on_scene_utc < dispatch_utc                              as is_on_scene_before_dispatch,
    dispatch_utc < received_utc                             as is_dispatch_before_received,
    not (on_scene_utc < received_utc)                        as is_call_to_arrival_order_valid,
    not (on_scene_utc < dispatch_utc)                        as is_dispatch_to_arrival_order_valid,
    data_as_of, data_loaded_at, data_updated_at, source_filename,
    source_file, file_row, bronze_loaded_at

from typed
