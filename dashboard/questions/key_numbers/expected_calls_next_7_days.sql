-- Expected demand calls (baseline) of the department from today, San Francisco local date,
-- to the last day of its outlook, and the dates that covers. The outlook
-- (marts.mart_outlook_department_hourly) covers the 7 days after the department's last
-- complete day, so from today it can cover fewer than 7 days.
with shown as (
    select date_local, expected_calls
    from marts.mart_outlook_department_hourly
    where department = {{department}}
      and date_local >= (now() at time zone 'America/Los_Angeles')::date
)
select
    round(sum(expected_calls))                                        as expected_calls,
    coalesce(to_char(min(date_local), 'FMMon FMDD') || ' – ' || to_char(max(date_local), 'FMMon FMDD')
             || ' (' || count(distinct date_local) || ' days)',
             'no outlook day from today on')                           as date_range
from shown
