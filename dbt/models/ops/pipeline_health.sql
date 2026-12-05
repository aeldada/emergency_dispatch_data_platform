{#
  Pipeline health (Stage 11, H7; owner decisions 2026-12-02). A view, always current.
  One row per step × source that appears in the run log (ops.run_log, a source written by
  Python and the Airflow callbacks; never a dbt model).

  Latest attempt: status, times, duration, rows moved, watermarks, api calls, error.
  History: last success, attempts, failed attempts and retries (all time and last 7 days).
  Freshness (per data source, shown separately, H5):
    last_loaded_at_utc     newest load time in bronze.loaded_files (the load ledger;
                           decision 2: not a scan of the Bronze tables)
    freshness_status       'warn' when older than var freshness_warn_after_hours, else 'pass'
    latest_event_hour_utc  newest call hour (Silver received_utc) / weather hour (Silver
                           hour_utc); NULL for weather_forecast (its hours lie in the future)

  Metric-only rows (the loader's four per-source rows, decision 4A) carry no status:
  they take status, times, duration and error from the task's row with source 'all'
  of the same run and attempt (status_from = 'task row').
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

    select 'fire_ems'::text as source, date_trunc('hour', max(received_utc)) as latest_event_hour_utc
    from {{ ref('fire_ems_call') }}
    union all
    select 'police', date_trunc('hour', max(received_utc))
    from {{ ref('police_call') }}
    union all
    select 'weather_history', max(hour_utc)
    from {{ ref('weather_history_hour') }}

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
    l.error                                 as latest_error,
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
where l.recency = 1
