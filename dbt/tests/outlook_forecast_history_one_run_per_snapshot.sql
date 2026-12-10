-- Every snapshot (department + issue_date) comes from one store: one run_id, one
-- snapshot time, one run date. A mix would mean a replace left rows of an older run.
-- Passes with 0 rows.
select department, issue_date,
       count(distinct run_id)          as run_ids,
       count(distinct snapshot_at_utc) as snapshot_times,
       count(distinct run_date)        as run_dates
from {{ ref('outlook_forecast_history') }}
group by 1, 2
having count(distinct run_id) > 1
    or count(distinct snapshot_at_utc) > 1
    or count(distinct run_date) > 1
