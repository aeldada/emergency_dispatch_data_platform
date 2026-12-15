-- Freshness per data source: the newest load into bronze, its age against the source's warn
-- threshold, and the newest event hour seen in the data (ops.pipeline_health, load step rows).
select
    source,
    freshness_status,
    to_char(last_loaded_at_utc, 'MM-DD HH24:MI')    as last_loaded,
    round(load_age_hours, 1)                                       as load_age_hours,
    warn_after_hours,
    to_char(latest_event_hour_utc, 'MM-DD HH24:MI') as newest_event_hour
from ops.pipeline_health
where step = 'load_to_postgres'
  and source <> 'all'
order by source
