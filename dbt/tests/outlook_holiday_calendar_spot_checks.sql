-- Fixed dates with their expected name and group in outlook_holiday_calendar, including
-- holidays on a weekend, eves on a weekend, and observed weekday dates and other days that
-- must not be in the calendar (expected name and group null). Returns the dates that differ.
with expected (date_local, holiday_name, holiday_group) as (
    values
        (date '2026-11-26', 'Thanksgiving Day',                     'major closure'),
        (date '2027-11-25', 'Thanksgiving Day',                     'major closure'),
        (date '2025-12-25', 'Christmas Day',                        'major closure'),
        (date '2022-12-25', 'Christmas Day',                        'major closure'),
        (date '2022-01-01', 'New Year''s Day',                      'major closure'),
        (date '2023-01-01', 'New Year''s Day',                      'major closure'),
        (date '2021-12-24', 'Christmas Eve',                        'eve'),
        (date '2022-12-24', 'Christmas Eve',                        'eve'),
        (date '2023-12-31', 'New Year''s Eve',                      'eve'),
        (date '2021-12-31', 'New Year''s Eve',                      'eve'),
        (date '2026-07-04', 'Independence Day',                     'other federal holiday'),
        (date '2021-07-04', 'Independence Day',                     'other federal holiday'),
        (date '2023-11-11', 'Veterans Day',                         'other federal holiday'),
        (date '2021-06-19', 'Juneteenth National Independence Day', 'other federal holiday'),
        (date '2026-01-19', 'Martin Luther King Jr. Day',           'other federal holiday'),
        (date '2026-07-03', null,                                   null),
        (date '2021-07-05', null,                                   null),
        (date '2022-12-26', null,                                   null),
        (date '2023-01-02', null,                                   null),
        (date '2023-11-10', null,                                   null),
        (date '2020-06-19', null,                                   null),
        (date '2026-11-27', null,                                   null)
)
select e.date_local, e.holiday_name as expected_name, e.holiday_group as expected_group,
       c.holiday_name as calendar_name, c.holiday_group as calendar_group
from expected e
left join {{ ref('outlook_holiday_calendar') }} c on c.date_local = e.date_local
where e.holiday_name is distinct from c.holiday_name
   or e.holiday_group is distinct from c.holiday_group
