-- lead_day = forecast_date - issue_date and lies in 1-7. Passes with 0 rows.
select department, issue_date, forecast_date, lead_day
from {{ ref('mart_outlook_accuracy_daily') }}
where lead_day <> forecast_date - issue_date
   or lead_day not between 1 and 7
