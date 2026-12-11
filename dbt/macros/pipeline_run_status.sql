{#
  The status of every pipeline run, judged from sources only (ops.run_log and
  ops.dbt_node_result), used by the views pipeline_run_status and pipeline_status. A view
  never reads another dbt view or table here: dbt drops a replaced relation with cascade.

  pipeline_status_as_of(): the time a run is judged at: var pipeline_status_as_of when set
  (unit tests), else now().

  pipeline_run_status_rows(): one row per run_id in ops.run_log.
    Task rows: the row with source 'all', or for a step without one (the ingests) its
    per-source row; latest attempt per run, step and source.
    Step state:
      success                                       ok
      failed                                        failed
      up_for_retry, as of past end + retry delay + step timeout     failed (retry never finished)
      up_for_retry, otherwise                       running (waiting for the retry)
      running (or empty), as of past start + step timeout           failed (still running)
      running (or empty), otherwise                 running
    A task killed from outside keeps its 'running' row; the timeout rule turns it into a
    failure. Step timeouts: var step_timeout_minutes, default_step_timeout_minutes.
    Reasons and their severity:
      a failed core step                            failed
      a failed or timed-out weather step            warning (the weather gate lets the core run on)
      a running step                                running
      dbt models or tests that failed or errored in the latest attempt of dbt_build or
      dbt_bronze_checks                             failed
      dbt test warnings there                       warning
      failures or warnings of the run counts call (step dbt_build_counts)    warning
      schema warnings of an ingest                  warning
      run incomplete: older than dagrun_timeout_hours, no dbt_build row and no failure or
      running step (tasks that were skipped are not logged)                  warning
    status: failed > running > warning > ok. A success after a retry is ok; retries counts
    the up_for_retry attempts of the run. started_at_utc: the first attempt's start.
#}

{% macro pipeline_status_as_of() -%}
    {%- set as_of = var('pipeline_status_as_of', '') -%}
    {%- if as_of -%} '{{ as_of }}'::timestamptz {%- else -%} now() {%- endif -%}
{%- endmacro %}


{% macro pipeline_run_status_rows() %}
{%- set weather_steps = ['ingest_weather_history', 'ingest_weather_forecast', 'check_weather_ingest'] -%}
with as_of as (

    select {{ pipeline_status_as_of() }} as as_of_utc

),

run_log as (

    select * from {{ source('ops', 'run_log') }}

),

task_rows as (

    select r.*
    from run_log as r
    where r.source = 'all'
       or not exists (select 1 from run_log as a
                      where a.run_id = r.run_id and a.step = r.step and a.source = 'all')

),

retries as (

    -- over all attempts: the run starts with the first attempt of its first task
    select run_id,
           count(*) filter (where status = 'up_for_retry')                      as retries,
           min(started_at_utc)                                                   as first_started_at_utc
    from task_rows
    group by 1

),

latest as (

    select *
    from (
        select t.*,
               row_number() over (partition by run_id, step, source order by attempt desc) as recency
        from task_rows as t
    ) as ranked
    where recency = 1

),

timeouts as (

    {%- for step, minutes in var('step_timeout_minutes').items() %}
    select '{{ step }}'::text as step, {{ minutes }}::integer as timeout_minutes
    {{ 'union all' if not loop.last }}
    {%- endfor %}

),

steps as (

    select
        l.run_id,
        l.step,
        l.status,
        l.started_at_utc,
        l.ended_at_utc,
        l.schema_warnings,
        coalesce(t.timeout_minutes, {{ var('default_step_timeout_minutes') }})   as timeout_minutes,
        l.step in ('{{ weather_steps | join("', '") }}')                          as is_weather_step,
        a.as_of_utc
    from latest as l
    left join timeouts as t using (step)
    cross join as_of as a

),

judged as (

    select
        s.*,
        case
            when s.status = 'success' then 'ok'
            when s.status = 'failed' then 'failed'
            when s.status = 'up_for_retry'
                 and s.as_of_utc > s.ended_at_utc
                                   + make_interval(mins => {{ var('retry_delay_minutes') }} + s.timeout_minutes)
                then 'failed'
            when s.status = 'up_for_retry' then 'running'
            when s.as_of_utc > s.started_at_utc + make_interval(mins => s.timeout_minutes) then 'failed'
            else 'running'
        end                                                                       as step_state,
        case
            when s.status = 'failed' then s.step || ' failed'
            when s.status = 'up_for_retry'
                 and s.as_of_utc > s.ended_at_utc
                                   + make_interval(mins => {{ var('retry_delay_minutes') }} + s.timeout_minutes)
                then s.step || ' retry did not finish within '
                     || ({{ var('retry_delay_minutes') }} + s.timeout_minutes) || ' min'
            when s.status = 'up_for_retry' then s.step || ' waiting for its retry'
            when s.status = 'success' then null
            when s.as_of_utc > s.started_at_utc + make_interval(mins => s.timeout_minutes)
                then s.step || ' still running after its ' || s.timeout_minutes || ' min timeout'
            else s.step || ' running'
        end                                                                       as step_reason
    from steps as s

),

node_latest as (

    select run_id, step, max(attempt) as attempt
    from {{ source('ops', 'dbt_node_result') }}
    group by 1, 2

),

node_problems as (

    select
        n.run_id,
        n.step,
        count(*) filter (where n.status in ('error', 'fail', 'runtime error'))   as failed_nodes,
        count(*) filter (where n.status = 'warn')                                as warned_nodes
    from {{ source('ops', 'dbt_node_result') }} as n
    join node_latest as l using (run_id, step, attempt)
    group by 1, 2

),

reasons as (

    select run_id,
           case when step_state = 'failed' and is_weather_step then 'warning' else step_state end as severity,
           step_reason as reason
    from judged
    where step_state <> 'ok'

    union all

    select run_id,
           case when step like '%\_counts' then 'warning' else 'failed' end,
           case when step like '%\_counts' then 'run counts call' else step end
               || ': ' || failed_nodes || ' models or tests failed'
    from node_problems
    where failed_nodes > 0

    union all

    select run_id, 'warning',
           case when step like '%\_counts' then 'run counts call' else step end
               || ': ' || warned_nodes || ' test warnings'
    from node_problems
    where warned_nodes > 0

    union all

    select run_id, 'warning', step || ': schema warnings'
    from judged
    where schema_warnings is not null

),

runs as (

    select
        j.run_id,
        min(j.started_at_utc)                                                     as started_at_utc,
        max(j.ended_at_utc)                                                       as ended_at_utc,
        count(*)                                                                  as steps_logged,
        count(*) filter (where j.step_state = 'failed')                           as steps_failed,
        count(*) filter (where j.step_state = 'running')                          as steps_running,
        bool_or(j.step = 'dbt_build')                                             as has_dbt_build,
        min(j.as_of_utc)                                                          as as_of_utc
    from judged as j
    group by 1

),

incomplete as (

    select r.run_id, 'warning' as severity,
           'run incomplete: no dbt_build row after the {{ var("dagrun_timeout_hours") }} h run timeout' as reason
    from runs as r
    join retries as rt using (run_id)
    where not r.has_dbt_build
      and r.as_of_utc > rt.first_started_at_utc + interval '{{ var("dagrun_timeout_hours") }} hours'
      and not exists (select 1 from reasons as x
                      where x.run_id = r.run_id and x.severity in ('failed', 'running'))

),

all_reasons as (

    select * from reasons
    union all
    select * from incomplete

),

summary as (

    select
        run_id,
        case
            when bool_or(severity = 'failed') then 'failed'
            when bool_or(severity = 'running') then 'running'
            else 'warning'
        end                                                                       as status,
        string_agg(reason, '; ' order by case severity when 'failed' then 1 when 'running' then 2 else 3 end,
                                         reason)                                  as reasons
    from all_reasons
    group by 1

),

dbt_counts as (

    select run_id,
           sum(failed_nodes) filter (where step not like '%\_counts')             as dbt_failed_nodes,
           sum(warned_nodes) filter (where step not like '%\_counts')             as dbt_test_warnings,
           sum(failed_nodes + warned_nodes) filter (where step like '%\_counts')  as run_counts_problems
    from node_problems
    group by 1

)

select
    r.run_id::text                                                                as run_id,
    case when r.run_id like 'scheduled\_\_%' then 'scheduled'
         when r.run_id like 'manual\_\_%' then 'manual'
         else 'other' end::text                                                   as run_type,
    coalesce(rt.first_started_at_utc, r.started_at_utc)::timestamptz              as started_at_utc,
    (case when coalesce(s.status, 'ok') <> 'running' then r.ended_at_utc end)::timestamptz
                                                                                  as ended_at_utc,
    r.steps_logged::integer                                                       as steps_logged,
    r.steps_failed::integer                                                       as steps_failed,
    r.steps_running::integer                                                      as steps_running,
    coalesce(rt.retries, 0)::integer                                              as retries,
    coalesce(d.dbt_failed_nodes, 0)::integer                                      as dbt_failed_nodes,
    coalesce(d.dbt_test_warnings, 0)::integer                                     as dbt_test_warnings,
    coalesce(d.run_counts_problems, 0)::integer                                   as run_counts_problems,
    coalesce(s.status, 'ok')::text                                                as status,
    s.reasons::text                                                               as reasons,
    r.as_of_utc::timestamptz                                                      as as_of_utc
from runs as r
left join summary as s using (run_id)
left join retries as rt using (run_id)
left join dbt_counts as d using (run_id)
{% endmacro %}
