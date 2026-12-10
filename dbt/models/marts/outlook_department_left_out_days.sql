{#
  marts.outlook_department_left_out_days: the days of outlook_department_input_days that are
  not input days of mart_outlook_department_hourly, one row per department and day, with
  the reason.
#}

select
    department,
    date_local,
    weekday_number,
    n_hours,
    day_calls,
    empty_hours,
    outage_reference_calls,
    round(100 * day_calls / nullif(outage_reference_calls, 0), 1)::numeric(6, 1)
                                                        as pct_of_outage_reference,
    holiday_name,
    exclusion_reason
from {{ ref('outlook_department_input_days') }}
where not is_input_day
