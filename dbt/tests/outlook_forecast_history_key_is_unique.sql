-- One row per department + issue_date + hour_utc. Passes with 0 rows.
select department, issue_date, hour_utc, count(*) as rows_found
from {{ ref('outlook_forecast_history') }}
group by 1, 2, 3
having count(*) > 1
