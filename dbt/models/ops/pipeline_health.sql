{#
  Pipeline health, a view: one row per step × source that appears in the run log.

  Reads only tables that Python creates and dbt never replaces (ops.run_log,
  ops.dbt_node_result, ops.source_event_hour, bronze.loaded_files), so a dbt build that
  replaces or fails a Silver table can never drop this view with it.

  Latest attempt: status, times, duration, rows moved, watermarks, api calls, schema
  warnings of an ingest step, error.
  History: last success, attempts, failed attempts and retries (all time and last 7 days).
  dbt steps: models and seeds that ended in error, and tests that failed or errored, in
  the latest attempt (ops.dbt_node_result; NULL for other steps or when none were stored).
  Freshness per data source:
    last_loaded_at_utc     newest load time in bronze.loaded_files (the load ledger)
    freshness_status       'warn' when older than var freshness_warn_after_hours, else 'pass'
    latest_event_hour_utc  newest event hour from the latest measurement in
                           ops.source_event_hour (fire_ems, police, weather_history)

  A per-source row whose status is still empty (task still running, or rows written
  before per-source status existed) takes status, times, duration and error from the
  task's row with source 'all' of the same run and attempt (status_from = 'task row').
#}

with run_log as (

    select * from {{ source('ops', 'run_log') }}

),

attempts as (

    select
        r.run_id,
        r.step,
        r.source,
        r.attempt,
        coalesce(r.status, t.status)                     as status,
        case when r.status is null and t.status is not null then 'task row'
             else 'own row' end                          as status_from,
        coalesce(r.started_at_utc, t.started_at_utc)     as started_at_utc,
        coalesce(r.ended_at_utc, t.ended_at_utc)         as ended_at_utc,
        coalesce(r.duration_s, t.duration_s)             as duration_s,
        r.rows_in,
        r.rows_out,
        r.rows_rejected,
        r.watermark_before,
        r.watermark_after,
        r.api_calls,
        r.source_run_id,
        r.schema_warnings,
        coalesce(r.error, t.error)                       as error
    from run_log as r
    left join run_log as t
        on  r.status is null
        and r.source <> 'all'
        and t.source = 'all'
        and t.run_id = r.run_id
        and t.step = r.step
        and t.attempt = r.attempt

),

ranked as (

    select
        *,
        row_number() over (
            partition by step, source
            order by started_at_utc desc nulls last, run_id desc, attempt desc
        ) as recency
    from attempts

),

history as (

    select
        step,
        source,
        max(ended_at_utc) filter (where status = 'success')                       as last_success_at_utc,
        count(*)                                                                  as attempts_total,
        count(*) filter (where status = 'failed')                                 as failed_total,
        count(*) filter (where status = 'up_for_retry')                           as retries_total,
        count(*) filter (where started_at_utc >= now() - interval '7 days')       as attempts_7d,
        count(*) filter (where status = 'failed'
                           and started_at_utc >= now() - interval '7 days')       as failed_7d,
        count(*) filter (where status = 'up_for_retry'
                           and started_at_utc >= now() - interval '7 days')       as retries_7d,
        avg(duration_s) filter (where status = 'success'
                                  and started_at_utc >= now() - interval '7 days') as avg_success_duration_s_7d
    from attempts
    group by step, source

),

loads as (

    select source, max(loaded_at) as last_loaded_at_utc
    from {{ source('bronze', 'loaded_files') }}
    group by source

),

thresholds as (

    {% for src, hours in var('freshness_warn_after_hours').items() %}
    select '{{ src }}'::text as source, {{ hours }}::integer as warn_after_hours
    {% if not loop.last %}union all{% endif %}
    {% endfor %}

),

events as (

    select source, latest_event_hour_utc
    from (
        select
            source,
            latest_event_hour_utc,
            row_number() over (partition by source order by measured_at_utc desc) as recency
        from {{ source('ops', 'source_event_hour') }}
    ) as measured
    where recency = 1

),

dbt_failures as (

    select
        run_id,
        step,
        attempt,
        count(*) filter (where resource_type not in ('test', 'unit_test')
                           and status = 'error')                          as models_failed,
        count(*) filter (where resource_type in ('test', 'unit_test')
                           and status in ('fail', 'error'))               as tests_failed
    from {{ source('ops', 'dbt_node_result') }}
    group by run_id, step, attempt

)

select
    l.step,
    l.source,
    l.run_id                                as latest_run_id,
    l.attempt                               as latest_attempt,
    l.status                                as latest_status,
    l.status_from,
    l.started_at_utc                        as latest_started_at_utc,
    l.ended_at_utc                          as latest_ended_at_utc,
    l.duration_s                            as latest_duration_s,
    l.rows_in,
    l.rows_out,
    l.rows_rejected,
    l.watermark_before,
    l.watermark_after,
    l.api_calls,
    l.source_run_id,
    l.schema_warnings                       as latest_schema_warnings,
    l.error                                 as latest_error,
    df.models_failed                        as latest_dbt_models_failed,
    df.tests_failed                         as latest_dbt_tests_failed,
    h.last_success_at_utc,
    h.attempts_total,
    h.failed_total,
    h.retries_total,
    h.attempts_7d,
    h.failed_7d,
    h.retries_7d,
    h.avg_success_duration_s_7d,
    ld.last_loaded_at_utc,
    round((extract(epoch from now() - ld.last_loaded_at_utc) / 3600.0)::numeric, 2) as load_age_hours,
    th.warn_after_hours,
    case
        when ld.last_loaded_at_utc is null or th.warn_after_hours is null then null
        when now() - ld.last_loaded_at_utc > th.warn_after_hours * interval '1 hour' then 'warn'
        else 'pass'
    end                                     as freshness_status,
    e.latest_event_hour_utc
from ranked as l
inner join history as h
    on h.step = l.step and h.source = l.source
left join loads as ld
    on ld.source = l.source
left join thresholds as th
    on th.source = l.source
left join events as e
    on e.source = l.source
left join dbt_failures as df
    on  df.run_id = l.run_id
    and df.step = l.step
    and df.attempt = l.attempt
where l.recency = 1
