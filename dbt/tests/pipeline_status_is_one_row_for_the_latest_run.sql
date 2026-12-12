-- pipeline_status has exactly one row, and its latest_run_id is the run with the newest start
-- in the run log (null when the log is empty). Passes with 0 rows.
with newest as (
    select run_id
    from {{ source('ops', 'run_log') }}
    group by run_id
    order by min(started_at_utc) desc nulls last, run_id desc
    limit 1
)

select 'row count' as problem, count(*)::text as found
from {{ ref('pipeline_status') }}
having count(*) <> 1

union all

select 'latest run', p.latest_run_id
from {{ ref('pipeline_status') }} as p
left join newest as n on true
where p.latest_run_id is distinct from n.run_id
