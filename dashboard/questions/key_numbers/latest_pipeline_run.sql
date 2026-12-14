-- Status and end time of the latest pipeline run, from ops.pipeline_status: the overall
-- status (the latest run's own status, or warning for an earlier failed run in the last 24 h
-- or a stale source), as on the Pipeline health tab.
select
    status,
    coalesce(to_char(ended_at_utc, 'YYYY-MM-DD HH24:MI') || ' UTC', 'not ended') as ended
from ops.pipeline_status
