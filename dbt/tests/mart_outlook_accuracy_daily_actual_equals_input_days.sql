-- actual_calls and exclusion_reason equal outlook_department_input_days for the forecast day;
-- both are null when the day has no input-day row yet. Passes with 0 rows.
select a.department, a.forecast_date, a.actual_calls, d.day_calls, a.exclusion_reason, d.exclusion_reason
from {{ ref('mart_outlook_accuracy_daily') }} as a
left join {{ ref('outlook_department_input_days') }} as d
    on d.department = a.department
   and d.date_local = a.forecast_date
where a.actual_calls is distinct from d.day_calls::numeric
   or a.exclusion_reason is distinct from d.exclusion_reason
