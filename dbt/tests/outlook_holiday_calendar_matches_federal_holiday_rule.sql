-- Every date from the first to the last calendar year of outlook_holiday_calendar has the
-- same holiday group in the calendar as by the date rule (macro outlook_holiday_group_rule):
-- holidays missing from the calendar, dates in the calendar that are not holidays by the
-- rule, and dates with another group. Passes with 0 rows.
with years as (
    select min(extract(year from date_local))::integer as first_year,
           max(extract(year from date_local))::integer as last_year
    from {{ ref('outlook_holiday_calendar') }}
),
dates as (
    select d::date as date_local
    from years y
    cross join generate_series(make_date(y.first_year, 1, 1), make_date(y.last_year, 12, 31),
                               interval '1 day') d
),
rule as (
    select date_local, {{ outlook_holiday_group_rule('date_local') }} as holiday_group
    from dates
)
select r.date_local, r.holiday_group as rule_group, c.holiday_group as calendar_group,
       c.holiday_name
from rule r
left join {{ ref('outlook_holiday_calendar') }} c on c.date_local = r.date_local
where r.holiday_group is distinct from c.holiday_group
union all
select c.date_local, null, c.holiday_group, c.holiday_name
from {{ ref('outlook_holiday_calendar') }} c
where not exists (select 1 from dates d where d.date_local = c.date_local)
