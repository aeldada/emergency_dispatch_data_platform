-- One row per department x issue date x forecast date. Passes with 0 rows.
select department, issue_date, forecast_date, count(*) as rows_found
from {{ ref('mart_outlook_accuracy_daily') }}
group by 1, 2, 3
having count(*) > 1
