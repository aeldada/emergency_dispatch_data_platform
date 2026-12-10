{#
  Data checks for outlook_method_backtest. Run on demand; not part of the build and not stored:
      bin/dbt.sh compile --select outlook_method_backtest_data_checks
  then run the compiled file with psql (read-only is enough).

  Day flags are the same as in outlook_method_backtest (department daily totals of
  demand_calls from mart_demand_hourly; days without calls count as 0):
    clock-change day = a local day with 23 or 25 hours
    outage day       = calls below outage_share x the median of the same weekday over the
                       outage_reference_weeks weeks before it
    incomplete day   = not an outage or clock-change day, with at least one local hour
                       without any call

  Sections:
    coverage per year     days present, days with calls, outage, incomplete and clock-change
                          days, per department and year from coverage_first_year
    holiday occurrences   occurrences per holiday group and department whose dates are
                          before first_origin, and how many of them are not excluded days
    level shift split     the split of the weekly mean police calls (outage days left out,
                          weeks Monday-Sunday from split_first_week) that removes the most
                          squared deviation, with at least min_split_weeks weeks per side
    year-over-year        per week (ending Sunday) and department: mean calls of the 28 days
                          ending that Sunday / mean of the 28 days ending 364 days earlier
                          (outage days left out), from yoy_first_week
#}

{%- set outage_share = 0.5 -%}
{%- set outage_reference_weeks = 8 -%}
{%- set coverage_first_year = 2016 -%}
{%- set first_origin = '2022-12-25' -%}
{%- set juneteenth_first_year = 2021 -%}
{%- set split_first_week = '2022-01-03' -%}
{%- set min_split_weeks = 8 -%}
{%- set yoy_first_week = '2023-01-01' -%}

with last_day as (
    select department, max(date_local) - 1 as last_complete_date
    from {{ ref('mart_demand_hourly') }}
    group by department
),

hours as (
    select hour_utc, date_local, weekday_number, month, year
    from {{ ref('dim_time') }}
    where date_local <= (select max(last_complete_date) from last_day)
),

department_hour as (
    select department, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2
),

day_stats as (
    select l.department, h.date_local,
           min(h.weekday_number)                              as weekday_number,
           min(h.month)                                       as month,
           min(h.year)                                        as year,
           count(*)                                           as n_hours,
           coalesce(sum(c.calls), 0)                          as calls,
           count(*) filter (where coalesce(c.calls, 0) = 0)   as empty_hours
    from last_day l
    join hours h on h.date_local <= l.last_complete_date
    left join department_hour c on c.department = l.department and c.hour_utc = h.hour_utc
    group by 1, 2
),

outage_reference as (
    select d.department, d.date_local,
           percentile_cont(0.5) within group (order by p.calls) as reference_calls
    from day_stats d
    join day_stats p on p.department = d.department
                    and p.weekday_number = d.weekday_number
                    and p.date_local between d.date_local - {{ 7 * outage_reference_weeks }}
                                         and d.date_local - 7
    group by 1, 2
),

days as (
    select d.*,
           d.n_hours <> 24                                                       as is_clock_change,
           coalesce(d.calls < {{ outage_share }} * r.reference_calls, false)
             and d.n_hours = 24                                                  as is_outage,
           d.empty_hours > 0 and d.n_hours = 24
             and not coalesce(d.calls < {{ outage_share }} * r.reference_calls, false)
                                                                                 as is_incomplete,
           case
               when (d.month = 12 and extract(day from d.date_local) = 25)
                 or (d.month = 1 and extract(day from d.date_local) = 1)
                 or (d.month = 11 and d.weekday_number = 4
                     and extract(day from d.date_local) between 22 and 28)
                   then 'major closure'
               when d.month = 12 and extract(day from d.date_local) in (24, 31)
                   then 'eve'
               when (d.month in (1, 2) and d.weekday_number = 1
                     and extract(day from d.date_local) between 15 and 21)
                 or (d.month = 5 and d.weekday_number = 1 and extract(day from d.date_local) >= 25)
                 or (d.month = 6 and extract(day from d.date_local) = 19
                     and d.year >= {{ juneteenth_first_year }})
                 or (d.month = 7 and extract(day from d.date_local) = 4)
                 or (d.month = 9 and d.weekday_number = 1 and extract(day from d.date_local) <= 7)
                 or (d.month = 10 and d.weekday_number = 1
                     and extract(day from d.date_local) between 8 and 14)
                 or (d.month = 11 and extract(day from d.date_local) = 11)
                   then 'other federal holiday'
           end                                                                   as holiday_group
    from day_stats d
    left join outage_reference r on r.department = d.department and r.date_local = d.date_local
),

coverage as (
    select department, year,
           count(*)                                  as n_days,
           count(*) filter (where calls > 0)         as n_days_with_calls,
           count(*) filter (where is_outage)         as n_outage,
           count(*) filter (where is_incomplete)     as n_incomplete,
           count(*) filter (where is_clock_change)   as n_clock_change,
           max(date_local)                           as last_day
    from days
    where year >= {{ coverage_first_year }}
    group by 1, 2
),

holiday_occurrences as (
    select department, holiday_group,
           count(*)                                                                   as n_occurrences,
           count(*) filter (where not (is_outage or is_incomplete or is_clock_change)) as n_not_excluded,
           min(date_local)                                                            as first_date
    from days
    where holiday_group is not null
      and date_local < date '{{ first_origin }}'
    group by 1, 2
),

police_week as (
    select date_trunc('week', date_local)::date as week_start, avg(calls) as calls_per_day
    from days
    where department = 'Police'
      and not is_outage
      and date_local >= date '{{ split_first_week }}'
    group by 1
    having count(*) = 7 or max(date_local) = (select last_complete_date from last_day
                                               where department = 'Police')
),

police_full_week as (
    select w.*,
           row_number() over (order by week_start)   as k,
           count(*) over ()                          as n,
           sum(calls_per_day) over (order by week_start) as cum_sum,
           sum(calls_per_day) over ()                as total_sum
    from police_week w
    where w.week_start + 6 <= (select last_complete_date from last_day where department = 'Police')
),

split_candidates as (
    select week_start + 7                                         as first_week_after,
           k                                                      as weeks_before,
           n - k                                                  as weeks_after,
           cum_sum / k                                            as mean_before,
           (total_sum - cum_sum) / (n - k)                        as mean_after,
           k * (cum_sum / k) ^ 2 + (n - k) * ((total_sum - cum_sum) / (n - k)) ^ 2
             - n * (total_sum / n) ^ 2                            as explained_square_sum
    from police_full_week
    where k >= {{ min_split_weeks }} and n - k >= {{ min_split_weeks }}
),

best_split as (
    select * from split_candidates order by explained_square_sum desc limit 1
),

rolling as (
    select department, date_local, weekday_number,
           avg(calls) over (partition by department order by date_local
                            range between interval '27 days' preceding and current row) as mean_28
    from days
    where not is_outage
),

yoy as (
    select c.department, c.date_local as week_end, c.mean_28 / p.mean_28 as ratio
    from rolling c
    join rolling p on p.department = c.department and p.date_local = c.date_local - 364
    where c.weekday_number = 7
      and c.date_local >= date '{{ yoy_first_week }}'
)

select 'coverage per year' as section, department, year::text as group_value,
       n_days, n_days_with_calls, n_outage, n_incomplete, n_clock_change,
       null::numeric as value_1, null::numeric as value_2, last_day::text as note
from coverage
union all
select 'holiday occurrences', department, holiday_group, n_occurrences, n_not_excluded,
       null, null, null, null, null,
       'dates from ' || first_date || ' to before {{ first_origin }}'
from holiday_occurrences
union all
select 'level shift split', 'Police', first_week_after::text, weeks_before, weeks_after,
       null, null, null, round(mean_before, 1), round(mean_after, 1),
       'first week after the split; value_1 = calls per day before, value_2 = after'
from best_split
union all
select 'year-over-year', department, week_end::text, null, null, null, null, null,
       round(ratio, 3), null, '28-day mean / same 28 days 364 days earlier'
from yoy
order by 1, 2, 3
