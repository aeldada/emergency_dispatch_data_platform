-- lead_day = forecast_date - issue_date and lies in 1-7; issue_date is the stored last
-- complete day and lead_day the stored forecast day number. Passes with 0 rows.
select department, issue_date, forecast_date, lead_day, last_complete_date, forecast_day_number
from {{ ref('outlook_forecast_history') }}
where lead_day <> forecast_date - issue_date
   or lead_day not between 1 and 7
   or issue_date <> last_complete_date
   or lead_day <> forecast_day_number
