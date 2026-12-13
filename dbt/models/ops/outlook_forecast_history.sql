{#
  ops.outlook_forecast_history: the latest department outlook per issue date, kept for
  the accuracy check. One snapshot per department and issue date; one row per snapshot and
  forecast hour (key: department + issue_date + hour_utc).

  Issue date = the department's last complete day: the forecast is made from data up to
  and including that day, for the 7 local days after it (lead_day 1-7).

  Incremental, delete+insert on (department, issue_date): each run takes the current
  mart_outlook_department_hourly and
    - adds it as a new snapshot when the department's issue date is new
      (earlier snapshots are never touched);
    - replaces only that department's snapshot of that issue date when it already exists
      (a rerun, or a later run whose last complete day has not moved on). The stored
      forecast is therefore the latest one for that issue date and may include
      late-arriving or corrected Bronze data.
  full_refresh: false, so dbt build --full-refresh never wipes the history.
  on_schema_change: fail, so a column change stops the build instead of altering the table;
  changing the columns needs a planned migration of the stored history.

  Weather columns (adjusted_expected_calls, weather_effect_pct, forecast_fetched_at_utc):
  the macro add_forecast_history_weather_columns (run-operation) adds them to the table as
  nullable columns; rows stored without them keep null there.

  This table is written by dbt (unlike run_log, dbt_node_result and source_event_hour,
  which Python owns).
#}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['department', 'issue_date'],
    full_refresh=false,
    on_schema_change='fail'
) }}

select
    o.department::text                                          as department,
    o.last_complete_date::date                                  as issue_date,
    o.date_local::date                                          as forecast_date,
    (o.date_local - o.last_complete_date)::integer              as lead_day,
    o.hour_utc::timestamptz                                     as hour_utc,
    o.hour_local::timestamp                                     as hour_local,
    o.expected_calls::numeric                                   as expected_calls,
    o.expected_day_calls::numeric                               as expected_day_calls,
    o.legacy_52_week_hour_of_week_mean_calls::numeric           as legacy_52_week_hour_of_week_mean_calls,
    o.last_complete_date::date                                  as last_complete_date,
    o.forecast_day_number::integer                              as forecast_day_number,
    o.as_of_date::date                                          as run_date,
    '{{ env_var("PIPELINE_RUN_ID", "manual") }}'::text          as run_id,
    now()::timestamptz                                          as snapshot_at_utc,
    o.adjusted_expected_calls::numeric                          as adjusted_expected_calls,
    o.weather_effect_pct::numeric                               as weather_effect_pct,
    o.forecast_fetched_at_utc::timestamptz                      as forecast_fetched_at_utc
from {{ ref('mart_outlook_department_hourly') }} as o
