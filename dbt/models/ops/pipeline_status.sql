{#
  ops.pipeline_status, a view: one row, the overall status of the pipeline.

  Latest run: the run with the newest start in ops.run_log (scheduled or manual), judged
  as in ops.pipeline_run_status (macros/pipeline_run_status.sql).
  status, the first that applies:
    unknown    the run log is empty
    failed     the latest run failed
    running    the latest run is still running within its step timeouts
    warning    the latest run has a warning, or an earlier run that started in the 24 hours
               before the as-of time failed, or a data source's newest load is older than its
               freshness threshold (var freshness_warn_after_hours, bronze.loaded_files)
    ok
  Reads only sources, like pipeline_health: dbt drops a replaced relation with cascade, so
  this view does not read the pipeline_run_status view.
#}

with run_status as (

    {{ pipeline_run_status_rows() }}

),

latest as (

    select *
    from run_status
    order by started_at_utc desc nulls last, run_id desc
    limit 1

),

earlier_24h as (

    select
        count(*)                                                     as runs,
        count(*) filter (where r.status = 'failed')                  as failed_runs,
        count(*) filter (where r.status = 'warning')                 as warning_runs
    from run_status as r
    cross join latest as l
    where r.run_id <> l.run_id
      and r.started_at_utc >= {{ pipeline_status_as_of() }} - interval '24 hours'

),

thresholds as (

    {%- for src, hours in var('freshness_warn_after_hours').items() %}
    select '{{ src }}'::text as source, {{ hours }}::integer as warn_after_hours
    {{ 'union all' if not loop.last }}
    {%- endfor %}

),

stale as (

    select string_agg(t.source, ', ' order by t.source)              as stale_sources
    from thresholds as t
    left join (
        select source, max(loaded_at) as last_loaded_at
        from {{ source('bronze', 'loaded_files') }}
        group by source
    ) as ld using (source)
    where ld.last_loaded_at is null
       or {{ pipeline_status_as_of() }} - ld.last_loaded_at > t.warn_after_hours * interval '1 hour'

),

one as (

    select {{ pipeline_status_as_of() }} as as_of_utc

)

select
    l.run_id::text                                                   as latest_run_id,
    l.run_type::text                                                 as run_type,
    l.started_at_utc::timestamptz                                    as started_at_utc,
    l.ended_at_utc::timestamptz                                      as ended_at_utc,
    l.status::text                                                   as run_status,
    (case
        when l.run_id is null then 'unknown'
        when l.status in ('failed', 'running') then l.status
        when l.status = 'warning' or e.failed_runs > 0 or s.stale_sources is not null then 'warning'
        else 'ok'
    end)::text                                                       as status,
    nullif(concat_ws('; ',
        l.reasons,
        case when e.failed_runs > 0
             then e.failed_runs || ' earlier run(s) failed in the last 24 h' end,
        case when s.stale_sources is not null
             then 'stale sources: ' || s.stale_sources end), '')::text
                                                                     as reasons,
    l.retries::integer                                               as retries,
    coalesce(e.runs, 0)::integer                                     as earlier_runs_last_24h,
    coalesce(e.failed_runs, 0)::integer                              as earlier_failed_runs_last_24h,
    coalesce(e.warning_runs, 0)::integer                             as earlier_warning_runs_last_24h,
    s.stale_sources::text                                            as stale_sources,
    o.as_of_utc::timestamptz                                         as as_of_utc
from one as o
left join latest as l on true
left join earlier_24h as e on true
left join stale as s on true
