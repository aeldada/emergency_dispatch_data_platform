{#
  Rolling-origin backtest of seven outlook methods, per department, hourly and per day.
  Run on demand; not part of the build and not stored:
      bin/dbt.sh compile --select outlook_method_backtest
  then run the compiled file dbt/target/compiled/emergency_dispatch/analyses/
  outlook_method_backtest.sql with psql (read-only is enough).

  Demand: department total of demand_calls per hour from mart_demand_hourly (all calls,
  including rows kept in Silver with a quarantine flag).

  Day flags (department daily totals; days without calls count as 0):
    clock-change day = a local day with 23 or 25 hours
    outage day       = calls below outage_share x the median of the same weekday over the
                       outage_reference_weeks weeks before it
    incomplete day   = not an outage or clock-change day, with at least one local hour
                       without any call
    excluded day     = any of the three

  Origins: every Sunday from first_origin to the department's last complete day (the day
  before its newest day in mart_demand_hourly). Each origin forecasts the next 7 days
  hourly. Only days from first_forecast_date to the last complete day are scored.
  Every input of a forecast is taken from days up to and including its origin.

  Methods:
    E         mean per service and hour of week over the history_weeks weeks ending at the
              origin, as in mart_outlook_hourly: days below low_day_share x the median of
              the same weekday in that window are left out (calls and hours); hours from
              the service's first call on; hours without calls count as 0; the department
              value is the sum over services
    Adaptive            level x weekday factor x hourly share
    Adaptive + holiday  level x weekday factor x holiday factor x hourly share
    Seasonal            level x weekday factor x month factor x hourly share
    Full                level x weekday factor x month factor x holiday factor x hourly share
    Adaptive + holiday, holidays left out
                        as Adaptive + holiday, but the level, the weekday factor and the
                        hourly share use only input days in no holiday group
    Adaptive, Adaptive + holiday, Seasonal and Full each run with level_week_counts weeks
    of level; Adaptive + holiday, holidays left out with holiday_free_level_week_counts.
  Components of these methods (excluded days are left out of every input):
    level          mean calls per day over the level weeks ending at the origin
    weekday factor over the history_weeks weeks ending at the origin: weekday mean / mean
                   of all days, divided by the mean of the 7 ratios
    hourly share   over the history_weeks weeks ending at the origin, per weekday: calls in
                   the local hour / calls of the weekday (the 24 shares sum to 1)
    month factor   per eligible year: month mean per day / year mean per day; averaged over
                   the eligible years and divided by the mean of the 12 values. Eligible:
                   month_factor_first_year up to the year before the forecast year, without
                   month_factor_left_out_years, and only years that end on or before the origin
    holiday factor per department and holiday group: holiday-day calls / mean calls of the
                   normal days of the same weekday holiday_reference_weeks weeks before and
                   after; averaged over the occurrences whose last reference day is on or
                   before the origin. Occurrences with fewer than min_holiday_reference_days
                   normal reference days are not used. Days outside the groups use 1.
                   Normal day = not excluded and in no holiday group.
  Holiday groups (actual dates; observed weekday holidays are normal days):
    major closure          Thanksgiving, 25 December, 1 January
    eve                    24 December, 31 December
    other federal holiday  Martin Luther King Jr. Day, Washington's Birthday, Memorial Day,
                           Juneteenth (from juneteenth_first_year), Independence Day,
                           Labor Day, Columbus Day, Veterans Day

  Scored days: a department's day is scored for all methods, or for none. It is not scored
  when it is an excluded day or when any method has no value for one of its hours; the
  numbers per reason are in the section 'excluded dates'.

  Errors: forecast minus actual. Hour level: one value per department and local hour;
  day level: one value per department and day. WAPE % = sum of absolute errors / actual
  calls; bias % = sum of errors / actual calls.

  Origin mode (var outlook_backtest_origin):
    weekly             (default) the weekly origins and scoring described above
    last complete day  one origin per department, its last complete day; the output is the
                       hourly forecast of every method for the horizon_days days after it, one
                       row per department, hour and method (no scoring)

  Output (weekly): one row per section, department, breakdown, group and method. Sections: run,
  check, excluded dates, holiday occurrences, summary, breakdown (year, day type,
  holiday group, level shift period).
#}

{%- set first_origin = '2022-12-25' -%}
{%- set first_forecast_date = '2023-01-01' -%}
{%- set horizon_days = 7 -%}
{%- set history_weeks = var('outlook_window_weeks', 52) -%}
{%- set low_day_share = var('outlook_low_day_share', 0.5) -%}
{%- set level_week_counts = [8, 13] -%}
{%- set holiday_free_level_week_counts = [8] -%}
{%- set outage_share = 0.5 -%}
{%- set outage_reference_weeks = 8 -%}
{%- set month_factor_first_year = 2017 -%}
{%- set month_factor_left_out_years = [2020, 2021] -%}
{%- set holiday_reference_weeks = 2 -%}
{%- set min_holiday_reference_days = 2 -%}
{%- set juneteenth_first_year = 2021 -%}
{%- set level_shift_start = '2025-07-14' -%}
{%- set level_shift_end = '2026-07-12' -%}
{%- set tolerance = var('decimal_comparison_tolerance') -%}
{%- set origin_mode = var('outlook_backtest_origin', 'weekly') -%}
{%- if origin_mode not in ['weekly', 'last complete day'] -%}
    {{ exceptions.raise_compiler_error("outlook_backtest_origin must be 'weekly' or 'last complete day'") }}
{%- endif -%}
{%- set methods = [('E', 'E: 52-week hour-of-week mean', 1)] -%}
{%- for w in level_week_counts -%}
    {%- do methods.append(('adaptive_' ~ w, 'Adaptive, level ' ~ w ~ ' weeks', 1 + loop.index)) -%}
{%- endfor -%}
{%- for w in level_week_counts -%}
    {%- do methods.append(('adaptive_holiday_' ~ w, 'Adaptive + holiday, level ' ~ w ~ ' weeks', 3 + loop.index)) -%}
{%- endfor -%}
{%- for w in level_week_counts -%}
    {%- do methods.append(('seasonal_' ~ w, 'Seasonal, level ' ~ w ~ ' weeks', 5 + loop.index)) -%}
{%- endfor -%}
{%- for w in level_week_counts -%}
    {%- do methods.append(('full_' ~ w, 'Full, level ' ~ w ~ ' weeks', 7 + loop.index)) -%}
{%- endfor -%}
{%- for w in holiday_free_level_week_counts -%}
    {%- do methods.append(('adaptive_holiday_x_' ~ w, 'Adaptive + holiday, holidays left out, level ' ~ w ~ ' weeks', 9 + loop.index)) -%}
{%- endfor -%}

with last_day as (
    select department, max(date_local) - 1 as last_complete_date
    from {{ ref('mart_demand_hourly') }}
    group by department
),

hours as (
    select t.hour_utc, t.date_local, t.hour_of_day, t.hour_of_week, t.weekday_number,
           t.month, t.year
    from {{ ref('dim_time') }} t
    where t.date_local <= (select max(last_complete_date) from last_day)
          {%- if origin_mode == 'last complete day' %} + {{ horizon_days }}{% endif %}
),

calendar as (
    -- one row per local day with its holiday group
    select c.*,
           case
               when (c.month = 12 and c.day_of_month = 25)
                 or (c.month = 1 and c.day_of_month = 1)
                 or (c.month = 11 and c.weekday_number = 4 and c.day_of_month between 22 and 28)
                   then 'major closure'
               when c.month = 12 and c.day_of_month in (24, 31)
                   then 'eve'
               when (c.month in (1, 2) and c.weekday_number = 1 and c.day_of_month between 15 and 21)
                 or (c.month = 5 and c.weekday_number = 1 and c.day_of_month >= 25)
                 or (c.month = 6 and c.day_of_month = 19 and c.year >= {{ juneteenth_first_year }})
                 or (c.month = 7 and c.day_of_month = 4)
                 or (c.month = 9 and c.weekday_number = 1 and c.day_of_month <= 7)
                 or (c.month = 10 and c.weekday_number = 1 and c.day_of_month between 8 and 14)
                 or (c.month = 11 and c.day_of_month = 11)
                   then 'other federal holiday'
           end as holiday_group
    from (
        select date_local, min(weekday_number) as weekday_number, min(month) as month,
               min(year) as year, extract(day from date_local)::integer as day_of_month
        from hours
        group by date_local
    ) c
),

department_hour as (
    select department, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2
),

day_stats as (
    -- one row per department and local day, days without calls included
    select l.department, h.date_local,
           min(h.weekday_number)                                 as weekday_number,
           min(h.month)                                          as month,
           min(h.year)                                           as year,
           count(*)                                              as n_hours,
           coalesce(sum(c.calls), 0)                             as calls,
           count(*) filter (where coalesce(c.calls, 0) = 0)      as empty_hours
    from last_day l
    join hours h on h.date_local <= l.last_complete_date
    left join department_hour c on c.department = l.department
                               and c.hour_utc = h.hour_utc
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

day_flags as (
    select d.*,
           d.n_hours <> 24                                                  as is_clock_change,
           coalesce(d.calls < {{ outage_share }} * r.reference_calls, false) as is_outage_raw,
           cal.holiday_group
    from day_stats d
    join calendar cal on cal.date_local = d.date_local
    left join outage_reference r on r.department = d.department
                                and r.date_local = d.date_local
),

days as (
    select department, date_local, weekday_number, month, year, n_hours, calls, empty_hours,
           holiday_group, is_clock_change,
           is_outage_raw and not is_clock_change                                as is_outage,
           empty_hours > 0 and not is_clock_change and not is_outage_raw         as is_incomplete,
           is_clock_change or is_outage_raw or empty_hours > 0                  as is_excluded
    from day_flags
),

clean_days as (
    select * from days where not is_excluded
),

clean_day_hour as (
    -- clean days have 24 local hours, one per hour of day
    select d.department, d.date_local, d.weekday_number, d.holiday_group, h.hour_of_day,
           coalesce(c.calls, 0) as calls
    from clean_days d
    join hours h on h.date_local = d.date_local
    left join department_hour c on c.department = d.department
                               and c.hour_utc = h.hour_utc
),

origins as (
    {%- if origin_mode == 'last complete day' %}
    select department, last_complete_date as origin_date
    from last_day
    {%- else %}
    select l.department, o::date as origin_date
    from last_day l
    cross join generate_series(date '{{ first_origin }}',
                               (select max(last_complete_date) from last_day),
                               interval '7 days') o
    where o::date <= l.last_complete_date
    {%- endif %}
),

forecast_days as (
    {%- if origin_mode == 'last complete day' %}
    -- the days after the origin have no data yet: no day is excluded
    select o.department, o.origin_date, c.date_local, c.weekday_number, c.month, c.year,
           c.holiday_group, false as is_clock_change, false as is_outage, false as is_incomplete,
           false as is_excluded,
           least(c.year - 1, extract(year from o.origin_date + 1)::integer - 1) as month_factor_last_year
    from origins o
    join calendar c on c.date_local between o.origin_date + 1 and o.origin_date + {{ horizon_days }}
    {%- else %}
    select o.department, o.origin_date, d.date_local, d.weekday_number, d.month, d.year,
           d.holiday_group, d.is_clock_change, d.is_outage, d.is_incomplete, d.is_excluded,
           least(d.year - 1, extract(year from o.origin_date + 1)::integer - 1) as month_factor_last_year
    from origins o
    join days d on d.department = o.department
               and d.date_local between o.origin_date + 1 and o.origin_date + {{ horizon_days }}
    where d.date_local >= date '{{ first_forecast_date }}'
    {%- endif %}
),

-- E ---------------------------------------------------------------------------------

service_first_call as (
    select department, service_source_value, min(hour_utc) as first_call_hour_utc
    from {{ ref('mart_demand_hourly') }}
    where demand_calls > 0
    group by 1, 2
),

service_hour as (
    select department, service_source_value, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2, 3
),

service_day_slot as (
    -- per service, local day and hour of week: hours from the service's first call on
    select s.department, s.service_source_value, h.date_local, h.hour_of_week,
           count(*)                    as n_hours,
           coalesce(sum(c.calls), 0)   as calls
    from service_first_call s
    join hours h on h.hour_utc >= s.first_call_hour_utc
    left join service_hour c on c.department = s.department
                            and c.service_source_value = s.service_source_value
                            and c.hour_utc = h.hour_utc
    group by 1, 2, 3, 4
),

e_origins as (
    -- backtest origins, plus each department's last complete day for the mart check
    select department, origin_date, false as is_check from origins
    union all
    select department, last_complete_date, true from last_day
),

e_window_days as (
    select o.department, o.origin_date, o.is_check, d.date_local, d.weekday_number, d.calls
    from e_origins o
    join days d on d.department = o.department
               and d.date_local between o.origin_date - {{ 7 * history_weeks - 1 }}
                                    and o.origin_date
),

e_weekday_median as (
    select department, origin_date, weekday_number,
           percentile_cont(0.5) within group (order by calls) as median_calls
    from e_window_days
    group by 1, 2, 3
),

e_left_out as (
    select w.department, w.origin_date, w.date_local
    from e_window_days w
    join e_weekday_median m on m.department = w.department
                           and m.origin_date = w.origin_date
                           and m.weekday_number = w.weekday_number
    where w.calls < {{ low_day_share }} * m.median_calls
),

e_service_slot as (
    select o.department, o.origin_date, o.is_check, s.service_source_value, s.hour_of_week,
           sum(s.calls)::numeric / sum(s.n_hours) as expected_calls
    from e_origins o
    join service_day_slot s on s.department = o.department
                           and s.date_local between o.origin_date - {{ 7 * history_weeks - 1 }}
                                                and o.origin_date
    where not exists (
        select 1 from e_left_out l
        where l.department = o.department
          and l.origin_date = o.origin_date
          and l.date_local = s.date_local
    )
    group by 1, 2, 3, 4, 5
),

e_slot as (
    select department, origin_date, is_check, hour_of_week, sum(expected_calls) as expected_calls
    from e_service_slot
    group by 1, 2, 3, 4
),

-- Components of Adaptive, Adaptive + holiday, Seasonal and Full ----------------------

level as (
    {%- for w in level_week_counts %}
    select o.department, o.origin_date, {{ w }} as level_weeks, avg(d.calls) as level_calls
    from origins o
    join clean_days d on d.department = o.department
                     and d.date_local between o.origin_date - {{ 7 * w - 1 }} and o.origin_date
    group by 1, 2, 3
    {{ 'union all' if not loop.last }}
    {%- endfor %}
),

history_days as (
    select o.department, o.origin_date, d.date_local, d.weekday_number, d.holiday_group, d.calls
    from origins o
    join clean_days d on d.department = o.department
                     and d.date_local between o.origin_date - {{ 7 * history_weeks - 1 }}
                                          and o.origin_date
),

weekday_ratio as (
    select w.department, w.origin_date, w.weekday_number, w.weekday_mean / a.day_mean as ratio
    from (
        select department, origin_date, weekday_number, avg(calls) as weekday_mean
        from history_days group by 1, 2, 3
    ) w
    join (
        select department, origin_date, avg(calls) as day_mean
        from history_days group by 1, 2
    ) a on a.department = w.department and a.origin_date = w.origin_date
),

weekday_factor as (
    select department, origin_date, weekday_number,
           ratio / avg(ratio) over (partition by department, origin_date) as factor,
           count(*) over (partition by department, origin_date)           as n_weekdays
    from weekday_ratio
),

hourly_share as (
    select o.department, o.origin_date, c.weekday_number, c.hour_of_day,
           sum(c.calls)::numeric
             / sum(sum(c.calls)) over (partition by o.department, o.origin_date, c.weekday_number)
               as share
    from origins o
    join clean_day_hour c on c.department = o.department
                         and c.date_local between o.origin_date - {{ 7 * history_weeks - 1 }}
                                              and o.origin_date
    group by 1, 2, 3, 4
),

-- Components without holiday days --------------------------------------------------------

level_without_holidays as (
    {%- for w in holiday_free_level_week_counts %}
    select o.department, o.origin_date, {{ w }} as level_weeks, avg(d.calls) as level_calls
    from origins o
    join clean_days d on d.department = o.department
                     and d.date_local between o.origin_date - {{ 7 * w - 1 }} and o.origin_date
                     and d.holiday_group is null
    group by 1, 2, 3
    {{ 'union all' if not loop.last }}
    {%- endfor %}
),

weekday_ratio_without_holidays as (
    select w.department, w.origin_date, w.weekday_number, w.weekday_mean / a.day_mean as ratio
    from (
        select department, origin_date, weekday_number, avg(calls) as weekday_mean
        from history_days where holiday_group is null group by 1, 2, 3
    ) w
    join (
        select department, origin_date, avg(calls) as day_mean
        from history_days where holiday_group is null group by 1, 2
    ) a on a.department = w.department and a.origin_date = w.origin_date
),

weekday_factor_without_holidays as (
    select department, origin_date, weekday_number,
           ratio / avg(ratio) over (partition by department, origin_date) as factor,
           count(*) over (partition by department, origin_date)           as n_weekdays
    from weekday_ratio_without_holidays
),

hourly_share_without_holidays as (
    select o.department, o.origin_date, c.weekday_number, c.hour_of_day,
           sum(c.calls)::numeric
             / sum(sum(c.calls)) over (partition by o.department, o.origin_date, c.weekday_number)
               as share
    from origins o
    join clean_day_hour c on c.department = o.department
                         and c.date_local between o.origin_date - {{ 7 * history_weeks - 1 }}
                                              and o.origin_date
                         and c.holiday_group is null
    group by 1, 2, 3, 4
),

year_month_ratio as (
    select m.department, m.year, m.month, m.month_mean / y.year_mean as ratio
    from (
        select department, year, month, avg(calls) as month_mean
        from clean_days group by 1, 2, 3
    ) m
    join (
        select department, year, avg(calls) as year_mean
        from clean_days group by 1, 2
    ) y on y.department = m.department and y.year = m.year
    where m.year >= {{ month_factor_first_year }}
      and m.year not in ({{ month_factor_left_out_years | join(', ') }})
),

month_factor_sets as (
    select distinct department, month_factor_last_year from forecast_days
),

month_factor_raw as (
    select s.department, s.month_factor_last_year, r.month,
           avg(r.ratio)            as ratio,
           count(*)                as n_years,
           min(r.year)             as first_year,
           max(r.year)             as last_year
    from month_factor_sets s
    join year_month_ratio r on r.department = s.department
                           and r.year <= s.month_factor_last_year
    group by 1, 2, 3
),

month_factor as (
    select department, month_factor_last_year, month, n_years, first_year, last_year,
           ratio / avg(ratio) over (partition by department, month_factor_last_year) as factor,
           count(*) over (partition by department, month_factor_last_year)           as n_months
    from month_factor_raw
),

holiday_reference as (
    select h.department, h.date_local, h.holiday_group, h.calls,
           count(r.date_local)  as n_reference_days,
           avg(r.calls)         as reference_calls
    from clean_days h
    left join clean_days r on r.department = h.department
                          and r.weekday_number = h.weekday_number
                          and r.holiday_group is null
                          and r.date_local between h.date_local - {{ 7 * holiday_reference_weeks }}
                                               and h.date_local + {{ 7 * holiday_reference_weeks }}
                          and r.date_local <> h.date_local
    where h.holiday_group is not null
    group by 1, 2, 3, 4
),

holiday_occurrence as (
    select department, date_local, holiday_group, n_reference_days,
           date_local + {{ 7 * holiday_reference_weeks }}  as last_reference_date,
           calls / reference_calls                          as ratio
    from holiday_reference
    where n_reference_days >= {{ min_holiday_reference_days }}
),

holiday_factor as (
    select o.department, o.origin_date, h.holiday_group,
           avg(h.ratio)  as factor,
           count(*)      as n_occurrences
    from origins o
    join holiday_occurrence h on h.department = o.department
                             and h.last_reference_date <= o.origin_date
    group by 1, 2, 3
),

-- Forecasts ----------------------------------------------------------------------------

forecast_hours as (
    select f.department, f.origin_date, f.date_local, f.weekday_number, f.month,
           f.holiday_group, f.month_factor_last_year, h.hour_utc, h.hour_of_day, h.hour_of_week,
           coalesce(c.calls, 0) as actual_calls
    from forecast_days f
    join hours h on h.date_local = f.date_local
    left join department_hour c on c.department = f.department
                               and c.hour_utc = h.hour_utc
    where not f.is_excluded
),

hour_forecast as (
    select fh.department, fh.date_local, fh.hour_utc, fh.holiday_group, fh.actual_calls,
           e.expected_calls                                                     as e
           {%- for w in level_week_counts %},
           l{{ w }}.level_calls * wf.factor * hs.share                          as adaptive_{{ w }},
           l{{ w }}.level_calls * wf.factor
             * case when fh.holiday_group is null then 1 else hf.factor end
             * hs.share                                                         as adaptive_holiday_{{ w }},
           l{{ w }}.level_calls * wf.factor * mf.factor * hs.share              as seasonal_{{ w }},
           l{{ w }}.level_calls * wf.factor * mf.factor
             * case when fh.holiday_group is null then 1 else hf.factor end
             * hs.share                                                         as full_{{ w }}
           {%- endfor %}
           {%- for w in holiday_free_level_week_counts %},
           lx{{ w }}.level_calls * wfx.factor
             * case when fh.holiday_group is null then 1 else hf.factor end
             * hsx.share                                                        as adaptive_holiday_x_{{ w }}
           {%- endfor %}
    from forecast_hours fh
    left join e_slot e on e.department = fh.department
                      and e.origin_date = fh.origin_date
                      and not e.is_check
                      and e.hour_of_week = fh.hour_of_week
    {%- for w in level_week_counts %}
    left join level l{{ w }} on l{{ w }}.department = fh.department
                            and l{{ w }}.origin_date = fh.origin_date
                            and l{{ w }}.level_weeks = {{ w }}
    {%- endfor %}
    left join weekday_factor wf on wf.department = fh.department
                               and wf.origin_date = fh.origin_date
                               and wf.weekday_number = fh.weekday_number
                               and wf.n_weekdays = 7
    left join month_factor mf on mf.department = fh.department
                             and mf.month_factor_last_year = fh.month_factor_last_year
                             and mf.month = fh.month
                             and mf.n_months = 12
    left join holiday_factor hf on hf.department = fh.department
                               and hf.origin_date = fh.origin_date
                               and hf.holiday_group = fh.holiday_group
    left join hourly_share hs on hs.department = fh.department
                             and hs.origin_date = fh.origin_date
                             and hs.weekday_number = fh.weekday_number
                             and hs.hour_of_day = fh.hour_of_day
    {%- for w in holiday_free_level_week_counts %}
    left join level_without_holidays lx{{ w }} on lx{{ w }}.department = fh.department
                                              and lx{{ w }}.origin_date = fh.origin_date
                                              and lx{{ w }}.level_weeks = {{ w }}
    {%- endfor %}
    left join weekday_factor_without_holidays wfx on wfx.department = fh.department
                                                 and wfx.origin_date = fh.origin_date
                                                 and wfx.weekday_number = fh.weekday_number
                                                 and wfx.n_weekdays = 7
    left join hourly_share_without_holidays hsx on hsx.department = fh.department
                                               and hsx.origin_date = fh.origin_date
                                               and hsx.weekday_number = fh.weekday_number
                                               and hsx.hour_of_day = fh.hour_of_day
),

computable_days as (
    select department, date_local,
           bool_and(
               {%- for m in methods %}
               {{ m[0] }} is not null{{ ' and' if not loop.last }}
               {%- endfor %}
           ) as is_computable
    from hour_forecast
    group by 1, 2
),

hour_error as (
    -- one row per scored department hour and method
    select h.department, h.date_local, m.method_order, m.method, h.actual_calls,
           m.forecast_calls, m.forecast_calls - h.actual_calls as error
    from hour_forecast h
    join computable_days c on c.department = h.department
                          and c.date_local = h.date_local
                          and c.is_computable
    cross join lateral (values
        {%- for m in methods %}
        ({{ m[2] }}, '{{ m[1] }}', h.{{ m[0] }}){{ ',' if not loop.last }}
        {%- endfor %}
    ) m(method_order, method, forecast_calls)
),

day_error as (
    select department, date_local, method_order, method,
           sum(actual_calls)                       as actual_calls,
           sum(forecast_calls)                     as forecast_calls,
           sum(forecast_calls) - sum(actual_calls) as error
    from hour_error
    group by 1, 2, 3, 4
),

scored_day_groups as (
    -- every scored day once per breakdown it belongs to
    select d.department, d.date_local, g.breakdown, g.group_order, g.group_value
    from (select distinct department, date_local from day_error) s
    join days d on d.department = s.department and d.date_local = s.date_local
    cross join lateral (values
        ('overall', 0, 'all scored days'),
        ('year', d.year, d.year::text),
        ('day type', case when d.weekday_number <= 5 then 1 else 2 end,
                     case when d.weekday_number <= 5 then 'weekday (Mon-Fri)' else 'weekend (Sat-Sun)' end),
        ('holiday group', case d.holiday_group when 'major closure' then 1 when 'eve' then 2
                                               when 'other federal holiday' then 3 else 4 end,
                          coalesce(d.holiday_group, 'normal day')),
        ('level shift period',
            case when d.date_local < date '{{ level_shift_start }}' then 1
                 when d.date_local <= date '{{ level_shift_end }}' then 2 else 3 end,
            case when d.date_local < date '{{ level_shift_start }}' then 'before {{ level_shift_start }}'
                 when d.date_local <= date '{{ level_shift_end }}'
                     then '{{ level_shift_start }} to {{ level_shift_end }}'
                 else 'after {{ level_shift_end }}' end)
    ) g(breakdown, group_order, group_value)
),

hour_metrics as (
    select g.department, g.breakdown, g.group_order, g.group_value, e.method_order, e.method,
           count(*)                                                       as n_hours,
           avg(abs(e.error))                                              as hour_mae,
           100 * sum(abs(e.error)) / nullif(sum(e.actual_calls), 0)       as hour_wape_pct,
           avg(e.error)                                                   as hour_bias,
           100 * sum(e.error) / nullif(sum(e.actual_calls), 0)            as hour_bias_pct
    from scored_day_groups g
    join hour_error e on e.department = g.department and e.date_local = g.date_local
    group by 1, 2, 3, 4, 5, 6
),

day_metrics as (
    select g.department, g.breakdown, g.group_order, g.group_value, e.method_order, e.method,
           count(*)                                                       as n_days,
           avg(e.actual_calls)                                            as actual_calls_per_day,
           avg(abs(e.error))                                              as day_mae,
           100 * sum(abs(e.error)) / nullif(sum(e.actual_calls), 0)       as day_wape_pct,
           avg(e.error)                                                   as day_bias,
           100 * sum(e.error) / nullif(sum(e.actual_calls), 0)            as day_bias_pct
    from scored_day_groups g
    join day_error e on e.department = g.department and e.date_local = g.date_local
    group by 1, 2, 3, 4, 5, 6
),

metrics as (
    select d.department, d.breakdown, d.group_order, d.group_value, d.method_order, d.method,
           d.n_days, h.n_hours, d.actual_calls_per_day,
           h.hour_mae, h.hour_wape_pct, h.hour_bias, h.hour_bias_pct,
           d.day_mae, d.day_wape_pct, d.day_bias, d.day_bias_pct
    from day_metrics d
    join hour_metrics h using (department, breakdown, group_order, group_value, method_order, method)
),

-- Checks and counts ---------------------------------------------------------------------

period_days as (
    select d.*
    from days d
    join last_day l on l.department = d.department
    where d.date_local between date '{{ first_forecast_date }}' and l.last_complete_date
),

excluded_dates as (
    select p.department,
           case when p.is_clock_change then 'clock-change day'
                when p.is_outage       then 'source outage day'
                when p.is_incomplete   then 'incomplete day (hour without calls)'
                when not coalesce(c.is_computable, false) then 'a method has no value'
           end as reason,
           count(*) as n_days
    from period_days p
    left join computable_days c on c.department = p.department and c.date_local = p.date_local
    where p.is_excluded or not coalesce(c.is_computable, false)
    group by 1, 2
),

mart_slot as (
    select department, hour_of_week, sum(expected_calls) as expected_calls
    from (
        select department, service_source_value, hour_of_week, avg(expected_calls) as expected_calls
        from {{ ref('mart_outlook_hourly') }}
        where area = 'Citywide'
        group by 1, 2, 3
    ) s
    group by 1, 2
),

e_mart_check as (
    select e.department,
           count(*)                                                        as n_slots,
           count(*) filter (where m.expected_calls is null
                               or abs(m.expected_calls - e.expected_calls) > {{ tolerance }})
                                                                           as n_different,
           max(abs(m.expected_calls - e.expected_calls))                   as max_abs_difference
    from e_slot e
    left join mart_slot m on m.department = e.department and m.hour_of_week = e.hour_of_week
    where e.is_check
    group by 1
),

component_check as (
    select 'scored days are the same for every method'                     as check_name,
           count(*) filter (where n_methods <> {{ methods | length }})     as n_failing,
           count(*)                                                         as n_checked
    from (select department, date_local, count(distinct method) as n_methods
          from day_error group by 1, 2) d
    {%- for w in level_week_counts %}
    union all
    select 'Adaptive + holiday {{ w }} weeks equals Adaptive {{ w }} weeks on normal days (hours)',
           count(*) filter (where h.adaptive_holiday_{{ w }} is distinct from h.adaptive_{{ w }}),
           count(*)
    from hour_forecast h
    join computable_days c on c.department = h.department
                          and c.date_local = h.date_local
                          and c.is_computable
    where h.holiday_group is null
    {%- endfor %}
    {%- for w in holiday_free_level_week_counts %}
    union all
    select 'level {{ w }} weeks without holidays equals level {{ w }} weeks where the level weeks hold no holiday (origins)',
           count(*) filter (where lx.level_calls is distinct from l.level_calls), count(*)
    from level l
    join level_without_holidays lx on lx.department = l.department
                                  and lx.origin_date = l.origin_date
                                  and lx.level_weeks = l.level_weeks
    where l.level_weeks = {{ w }}
      and not exists (
          select 1 from clean_days d
          where d.department = l.department
            and d.holiday_group is not null
            and d.date_local between l.origin_date - {{ 7 * w - 1 }} and l.origin_date)
    {%- endfor %}
    union all
    select 'hourly shares without holidays equal the hourly shares where the weekday has no holiday in the weeks (origin x weekday)',
           count(*) filter (where n_different > 0), count(*)
    from (
        select s.department, s.origin_date, s.weekday_number,
               count(*) filter (where sx.share is distinct from s.share) as n_different
        from hourly_share s
        left join hourly_share_without_holidays sx on sx.department = s.department
                                                  and sx.origin_date = s.origin_date
                                                  and sx.weekday_number = s.weekday_number
                                                  and sx.hour_of_day = s.hour_of_day
        where not exists (
            select 1 from history_days h
            where h.department = s.department and h.origin_date = s.origin_date
              and h.weekday_number = s.weekday_number and h.holiday_group is not null)
        group by 1, 2, 3
    ) c
    union all
    select 'hourly shares without holidays of a weekday sum to 1',
           count(*) filter (where abs(total - 1) > {{ tolerance }}), count(*)
    from (select department, origin_date, weekday_number, sum(share) as total
          from hourly_share_without_holidays group by 1, 2, 3) s
    union all
    select 'weekday factors without holidays average to 1 (7 per origin)',
           count(*) filter (where abs(mean_factor - 1) > {{ tolerance }} or n <> 7), count(*)
    from (select department, origin_date, avg(factor) as mean_factor, count(*) as n
          from weekday_factor_without_holidays group by 1, 2) w
    union all
    select 'hourly shares of a weekday sum to 1'                            as check_name,
           count(*) filter (where abs(total - 1) > {{ tolerance }})         as n_failing,
           count(*)                                                         as n_checked
    from (select department, origin_date, weekday_number, sum(share) as total
          from hourly_share group by 1, 2, 3) s
    union all
    select 'weekday factors average to 1 (7 per origin)',
           count(*) filter (where abs(mean_factor - 1) > {{ tolerance }} or n <> 7), count(*)
    from (select department, origin_date, avg(factor) as mean_factor, count(*) as n
          from weekday_factor group by 1, 2) w
    union all
    select 'month factors average to 1 (12 per year set)',
           count(*) filter (where abs(mean_factor - 1) > {{ tolerance }} or n <> 12), count(*)
    from (select department, month_factor_last_year, avg(factor) as mean_factor, count(*) as n
          from month_factor group by 1, 2) m
    union all
    select 'month factor years end on or before the origin',
           count(*) filter (where make_date(month_factor_last_year, 12, 31) > origin_date), count(*)
    from forecast_days
    union all
    select 'holiday occurrences used end on or before the origin',
           count(*) filter (where h.last_reference_date > o.origin_date), count(*)
    from origins o
    join holiday_occurrence h on h.department = o.department
                             and h.last_reference_date <= o.origin_date
),

holiday_counts as (
    -- occurrences available to the first origin, and holiday days left without a factor input
    select h.department, h.holiday_group,
           count(*) filter (where h.n_reference_days >= {{ min_holiday_reference_days }}
                              and h.date_local + {{ 7 * holiday_reference_weeks }} <= date '{{ first_origin }}')
                                                                           as n_at_first_origin,
           count(*) filter (where h.n_reference_days >= {{ min_holiday_reference_days }})
                                                                           as n_used_total,
           count(*) filter (where h.n_reference_days < 4
                              and h.n_reference_days >= {{ min_holiday_reference_days }})
                                                                           as n_with_fewer_than_4_reference_days,
           count(*) filter (where h.n_reference_days < {{ min_holiday_reference_days }})
                                                                           as n_not_used
    from holiday_reference h
    group by 1, 2
),

output as (
    select 0 as section_order, 'run' as section, null::text as department, null::text as breakdown,
           0 as group_order, null::text as group_value, 0 as method_order, null::text as method,
           null::bigint as n_days, null::bigint as n_hours, null::numeric as actual_calls_per_day,
           null::numeric as hour_mae, null::numeric as hour_wape_pct, null::numeric as hour_bias,
           null::numeric as hour_bias_pct, null::numeric as day_mae, null::numeric as day_wape_pct,
           null::numeric as day_bias, null::numeric as day_bias_pct,
           'run on ' || current_date || '; forecast days {{ first_forecast_date }} to '
           || string_agg(department || ' ' || last_complete_date, ', ' order by department)
           || '; origins from {{ first_origin }}, weekly' as note
    from last_day
    union all
    select 1, 'check', department, 'E equals mart_outlook_hourly Citywide per hour of week', 0, null,
           0, null, n_slots, null, null, null, null, null, null, null, null, null, null,
           case when n_different = 0 then 'pass' else 'fail: ' || n_different || ' slots differ' end
           || '; max abs difference ' || coalesce(round(max_abs_difference, 9)::text, 'n/a')
    from e_mart_check
    union all
    select 1, 'check', null, check_name, 0, null, 0, null, n_checked, null, null,
           null, null, null, null, null, null, null, null,
           case when n_failing = 0 then 'pass' else 'fail: ' || n_failing end
    from component_check
    union all
    select 2, 'excluded dates', department, 'reason', 0, reason, 0, null, n_days, null, null,
           null, null, null, null, null, null, null, null, null
    from excluded_dates
    union all
    select 2, 'excluded dates', p.department, 'forecast days in period', 0, 'all', 0, null,
           count(*), null, null, null, null, null, null, null, null, null, null,
           count(*) filter (where c.is_computable and not p.is_excluded) || ' scored'
    from period_days p
    left join computable_days c on c.department = p.department and c.date_local = p.date_local
    group by p.department
    union all
    select 3, 'holiday occurrences', department, 'holiday group', 0, holiday_group, 0, null,
           n_used_total, null, null, null, null, null, null, null, null, null, null,
           n_at_first_origin || ' usable at the first origin; '
           || n_with_fewer_than_4_reference_days || ' with 2-3 normal reference days; '
           || n_not_used || ' not used (fewer than {{ min_holiday_reference_days }})'
    from holiday_counts
    union all
    select case when breakdown = 'overall' then 4 else 5 end,
           case when breakdown = 'overall' then 'summary' else 'breakdown' end,
           department, breakdown, group_order, group_value, method_order, method,
           n_days, n_hours, round(actual_calls_per_day, 1),
           round(hour_mae, 3), round(hour_wape_pct, 2), round(hour_bias, 3), round(hour_bias_pct, 2),
           round(day_mae, 2), round(day_wape_pct, 2), round(day_bias, 2), round(day_bias_pct, 2),
           null
    from metrics
)

{%- if origin_mode == 'last complete day' %}
select h.department, h.hour_utc, h.date_local, f.origin_date, m.method_order, m.method,
       m.forecast_calls
from hour_forecast h
join forecast_hours f on f.department = h.department and f.hour_utc = h.hour_utc
cross join lateral (values
    {%- for m in methods %}
    ({{ m[2] }}, '{{ m[1] }}', h.{{ m[0] }}){{ ',' if not loop.last }}
    {%- endfor %}
) m(method_order, method, forecast_calls)
order by h.department, h.hour_utc, m.method_order
{%- else %}
select section, department, breakdown, group_value, method, n_days, n_hours,
       actual_calls_per_day, hour_mae, hour_wape_pct, hour_bias, hour_bias_pct,
       day_mae, day_wape_pct, day_bias, day_bias_pct, note
from output
order by section_order, breakdown, department nulls first, group_order, group_value, method_order
{%- endif %}
