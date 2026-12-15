-- Expected demand calls (baseline) per local day of the department, from today, San Francisco
-- local date, to the last day of its outlook (marts.mart_outlook_department_hourly). The day
-- is a text label (e.g. Mon Dec 14); the rows come in date order.
select
    to_char(date_local, 'Dy Mon FMDD') as day,
    round(sum(expected_calls))         as expected_calls
from marts.mart_outlook_department_hourly
where department = {{department}}
  and date_local >= (now() at time zone 'America/Los_Angeles')::date
group by date_local
order by date_local
