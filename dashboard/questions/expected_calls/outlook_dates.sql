-- The dates behind the expected calls of the department: the days shown (from today, San
-- Francisco local date, to the last outlook day), the days the outlook covers, and the last
-- complete day of data it is built from (marts.mart_outlook_department_hourly).
select
    coalesce(to_char(min(date_local) filter (where date_local >= (now() at time zone 'America/Los_Angeles')::date),
                     'FMMon FMDD')
             || ' – ' || to_char(max(date_local), 'FMMon FMDD')
             || ' (' || count(distinct date_local)
                          filter (where date_local >= (now() at time zone 'America/Los_Angeles')::date)
             || ' days)',
             'no outlook day from today on')                                       as days_shown,
    to_char(min(date_local), 'FMMon FMDD') || ' – ' || to_char(max(date_local), 'FMMon FMDD') as outlook_days,
    to_char(max(last_complete_date), 'FMMon FMDD')                                 as data_up_to,
    to_char(max(as_of_date), 'FMMon FMDD')                                         as built_on
from marts.mart_outlook_department_hourly
where department = {{department}}
