-- The 20 newest pipeline runs with their status, retries and reasons (ops.pipeline_run_status).
-- Run = run type and the timestamp of the run_id (UTC), as on the other cards. A manual
-- rerun is its own row with run type manual; a retried task shows in retries.
select
    split_part(run_id, '__', 1) || ' ' || substr(split_part(run_id, '__', 2), 1, 16) as run,
    run_type,
    to_char(started_at_utc, 'YYYY-MM-DD HH24:MI')                                   as started,
    to_char(ended_at_utc, 'YYYY-MM-DD HH24:MI')                                     as ended,
    status,
    retries,
    reasons
from ops.pipeline_run_status
order by started_at_utc desc
limit 20
