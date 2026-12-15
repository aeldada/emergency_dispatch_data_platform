-- The overall pipeline status (one row): the latest run's own status plus earlier failed
-- runs of the last 24 hours and stale sources, judged by ops.pipeline_status.
select
    status,
    coalesce(reasons, '–') as reasons,
    run_status,
    split_part(latest_run_id, '__', 1) || ' ' || substr(split_part(latest_run_id, '__', 2), 1, 16) as run,
    to_char(started_at_utc, 'YYYY-MM-DD HH24:MI') || ' UTC'                                     as started,
    coalesce(to_char(ended_at_utc, 'YYYY-MM-DD HH24:MI') || ' UTC', 'not ended')               as ended,
    retries
from ops.pipeline_status
