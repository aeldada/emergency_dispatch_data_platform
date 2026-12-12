-- One row per run_id in the run log, and a reason exactly when the status is not ok.
-- Passes with 0 rows.
with logged as (select distinct run_id from {{ source('ops', 'run_log') }})

select coalesce(l.run_id, s.run_id) as run_id, 'run missing or extra' as problem
from logged as l
full join {{ ref('pipeline_run_status') }} as s using (run_id)
where l.run_id is null or s.run_id is null

union all

select run_id, 'reasons do not match status'
from {{ ref('pipeline_run_status') }}
where (reasons is null) <> (status = 'ok')
