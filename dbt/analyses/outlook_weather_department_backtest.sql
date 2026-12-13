{#
  Backtest of the department weather adjustment (mart_outlook_department_hourly), on
  observed 2026 weather. Label: "department level, 2026, observed weather". Separate from
  outlook_weather_backtest.sql (service level, fixed 2024-2025 baseline).
  Run on demand; not part of the build and not stored:
      bin/dbt.sh compile --select outlook_weather_department_backtest
  then run the compiled file dbt/target-host/compiled/emergency_dispatch/analyses/
  outlook_weather_department_backtest.sql with psql. Reads only.

  Baseline: the department outlook formula of mart_outlook_department_hourly, recomputed
  walk-forward as of each issue date (every 7 days, the first one on backtest_first_issue_date)
  from the input days up to and including that issue date: level, weekday factor, holiday
  factor and hourly share exactly as in the mart, with the same variables. Each issue date
  forecasts its 7 following local days (lead days 1-7).
  Adjusted: baseline x (1 + selected_effect_pct / 100), with the department effect from
  weather_effect_department_selection for the observed rain and gust class of the hour in
  fct_weather_hour (precipitation of the value labelled h+1, gusts of h). The forecast
  download is taken to be on the run day, the day after the issue date (as in the scheduled
  runs), so the 4-day lead limit (var outlook_weather_max_lead_days) allows lead days 1-5.
  Actual: day_calls of outlook_department_input_days (the accuracy mart's definition); days
  with an exclusion reason are left out, as in mart_outlook_accuracy_daily. Forecast days run
  from backtest_start_date to the department's last complete day.

  Limitations: observed weather acts like a perfect forecast, so the result with real
  forecasts can be worse (the stored forecast downloads do not cover the period). Heavy rain is not
  adjusted (no measured department effect). Exclusions use today's data.

  Output: one row per section and group. Sections: run, check, day level (weather days /
  other days / all days, per department and lead day group), flagged hour level.
  Checks: the baseline at each department's current issue date equals
  mart_outlook_department_hourly.expected_calls on every hour; Police adjusted = baseline;
  hours without observed weather.
#}

{%- set backtest_start_date = '2026-01-01' -%}
{%- set backtest_first_issue_date = '2025-12-31' -%}
{%- set max_lead = var('outlook_weather_max_lead_days') -%}
{%- set horizon = var('outlook_horizon_days') -%}
{%- set level_weeks = var('outlook_level_weeks') -%}
{%- set shape_weeks = var('outlook_shape_weeks') -%}
{%- set reference_weeks = var('outlook_holiday_reference_weeks') -%}
{%- set min_reference_days = var('outlook_holiday_min_reference_days') -%}
{%- set tolerance = var('decimal_comparison_tolerance') -%}

with last_day as (
    select department, window_end_date as last_complete_date
    from ({{ outlook_window() }}) w
),

issue as (
    -- walk-forward issue dates, plus the current issue date (used only for the check)
    select l.department, i::date as issue_date, false as is_current_check
    from last_day l
    cross join generate_series(date '{{ backtest_first_issue_date }}',
                               (select max(last_complete_date) from last_day) - 1,
                               interval '7 day') as i
    where i::date < l.last_complete_date
    union all
    select department, last_complete_date, true
    from last_day
),

input_days as (
    select department, date_local, weekday_number, day_calls::numeric as day_calls,
           holiday_group
    from {{ ref('outlook_department_input_days') }}
    where is_input_day
),

normal_days as (
    select * from input_days where holiday_group is null
),

department_hour as (
    select department, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2
),

normal_day_hour as (
    -- calls per normal input day and local hour of day
    select d.department, d.date_local, d.weekday_number, t.hour_of_day,
           coalesce(c.calls, 0) as calls
    from normal_days d
    join {{ ref('dim_time') }} t on t.date_local = d.date_local
    left join department_hour c on c.department = d.department and c.hour_utc = t.hour_utc
),

level as (
    select i.department, i.issue_date, avg(d.day_calls) as level_calls
    from issue i
    join normal_days d on d.department = i.department
                      and d.date_local between i.issue_date - {{ 7 * level_weeks - 1 }} and i.issue_date
    group by 1, 2
),

weekday_ratio as (
    select w.department, w.issue_date, w.weekday_number, w.weekday_mean / a.day_mean as ratio
    from (
        select i.department, i.issue_date, d.weekday_number, avg(d.day_calls) as weekday_mean
        from issue i
        join normal_days d on d.department = i.department
                          and d.date_local between i.issue_date - {{ 7 * shape_weeks - 1 }} and i.issue_date
        group by 1, 2, 3
    ) w
    join (
        select i.department, i.issue_date, avg(d.day_calls) as day_mean
        from issue i
        join normal_days d on d.department = i.department
                          and d.date_local between i.issue_date - {{ 7 * shape_weeks - 1 }} and i.issue_date
        group by 1, 2
    ) a on a.department = w.department and a.issue_date = w.issue_date
),

weekday_factor as (
    select department, issue_date, weekday_number,
           ratio / avg(ratio) over (partition by department, issue_date) as factor
    from weekday_ratio
),

hourly_share as (
    select department, issue_date, weekday_number, hour_of_day,
           calls::numeric / sum(calls) over (partition by department, issue_date, weekday_number) as share
    from (
        select i.department, i.issue_date, h.weekday_number, h.hour_of_day, sum(h.calls) as calls
        from issue i
        join normal_day_hour h on h.department = i.department
                              and h.date_local between i.issue_date - {{ 7 * shape_weeks - 1 }} and i.issue_date
        group by 1, 2, 3, 4
    ) s
),

holiday_reference as (
    select h.department, h.date_local, h.holiday_group, h.day_calls,
           count(r.date_local) as n_reference_days,
           avg(r.day_calls)    as reference_calls
    from input_days h
    left join input_days r on r.department = h.department
                          and r.weekday_number = h.weekday_number
                          and r.holiday_group is null
                          and r.date_local between h.date_local - {{ 7 * reference_weeks }}
                                               and h.date_local + {{ 7 * reference_weeks }}
                          and r.date_local <> h.date_local
    where h.holiday_group is not null
    group by 1, 2, 3, 4
),

holiday_factor as (
    select i.department, i.issue_date, h.holiday_group,
           avg(h.day_calls / h.reference_calls) as factor
    from issue i
    join holiday_reference h on h.department = i.department
                            and h.date_local + {{ 7 * reference_weeks }} <= i.issue_date
    where h.n_reference_days >= {{ min_reference_days }}
    group by 1, 2, 3
),

forecast_hour as (
    select
        i.department, i.issue_date, i.is_current_check,
        t.hour_utc, t.date_local,
        (t.date_local - i.issue_date)                                     as lead_day,
        (lv.level_calls * wf.factor
           * case when cal.holiday_group is null then 1 else hf.factor end
           * hs.share)                                                    as baseline_calls,
        w.rain_class, w.gust_class
    from issue i
    join {{ ref('dim_time') }} t
      on t.date_local between i.issue_date + 1 and i.issue_date + {{ horizon }}
    left join {{ ref('outlook_holiday_calendar') }} cal on cal.date_local = t.date_local
    left join level lv on lv.department = i.department and lv.issue_date = i.issue_date
    left join weekday_factor wf on wf.department = i.department and wf.issue_date = i.issue_date
                               and wf.weekday_number = t.weekday_number
    left join hourly_share hs on hs.department = i.department and hs.issue_date = i.issue_date
                             and hs.weekday_number = t.weekday_number
                             and hs.hour_of_day = t.hour_of_day
    left join holiday_factor hf on hf.department = i.department and hf.issue_date = i.issue_date
                               and hf.holiday_group = cal.holiday_group
    left join {{ ref('fct_weather_hour') }} w on w.hour_utc = t.hour_utc
),

hour_result as (
    select
        f.*,
        coalesce(a.calls, 0)                                              as actual_calls,
        s.selected_effect_pct,
        f.baseline_calls * (1 + coalesce(s.selected_effect_pct, 0) / 100) as adjusted_calls,
        s.selected_effect_pct is not null                                 as is_adjusted
    from forecast_hour f
    left join {{ ref('weather_effect_department_selection') }} s
      on s.department = f.department
     and s.rain_class = f.rain_class
     and s.gust_class = f.gust_class
     and f.lead_day - 1 <= {{ max_lead }}
    left join department_hour a on a.department = f.department and a.hour_utc = f.hour_utc
    cross join last_day ld
    where ld.department = f.department
      and not f.is_current_check
      and f.date_local between date '{{ backtest_start_date }}' and ld.last_complete_date
),

day_result as (
    select h.department, h.issue_date, h.date_local, h.lead_day,
           d.day_calls                    as actual_calls,
           sum(h.baseline_calls)          as baseline_calls,
           sum(h.adjusted_calls)          as adjusted_calls,
           bool_or(h.is_adjusted)         as is_weather_day
    from hour_result h
    join input_days d on d.department = h.department and d.date_local = h.date_local
    group by 1, 2, 3, 4, 5
),

compared as (
    select 'day level' as section, department,
           case when lead_day - 1 <= {{ max_lead }} then 'lead days 1-{{ max_lead + 1 }}'
                else 'lead days {{ max_lead + 2 }}-{{ horizon }}' end as lead_group,
           case when is_weather_day then 'weather days' else 'other days' end as comparison_group,
           'days' as units, actual_calls, baseline_calls, adjusted_calls
    from day_result
    union all
    select 'day level', department, 'all lead days', 'all days', 'days',
           actual_calls, baseline_calls, adjusted_calls
    from day_result
    union all
    select 'flagged hour level', department, 'all lead days', 'adjusted hours', 'hours',
           actual_calls, baseline_calls, adjusted_calls
    from hour_result
    where is_adjusted
      and date_local in (select date_local from input_days i where i.department = hour_result.department)
),

error_summary as (
    select
        section, department, lead_group, comparison_group, units,
        count(*)                                                       as n,
        sum(actual_calls)                                              as actual_calls,
        sum(baseline_calls)                                            as baseline_calls,
        sum(adjusted_calls)                                            as adjusted_calls,
        avg(abs(baseline_calls - actual_calls))                        as baseline_mean_abs_error,
        avg(abs(adjusted_calls - actual_calls))                        as adjusted_mean_abs_error,
        avg(baseline_calls - actual_calls)                             as baseline_bias,
        avg(adjusted_calls - actual_calls)                             as adjusted_bias,
        100 * sum(abs(baseline_calls - actual_calls)) / nullif(sum(actual_calls), 0)
                                                                       as baseline_wape_pct,
        100 * sum(abs(adjusted_calls - actual_calls)) / nullif(sum(actual_calls), 0)
                                                                       as adjusted_wape_pct
    from compared
    group by 1, 2, 3, 4, 5
),

current_check as (
    select f.department,
           count(*)                                                             as n_hours,
           count(*) filter (where o.hour_utc is null
                               or abs(o.expected_calls - f.baseline_calls) > {{ tolerance }}
                               or f.baseline_calls is null)                     as n_different,
           max(abs(o.expected_calls - f.baseline_calls))                        as max_difference
    from forecast_hour f
    left join {{ ref('mart_outlook_department_hourly') }} o
      on o.department = f.department and o.hour_utc = f.hour_utc
    where f.is_current_check
    group by 1
),

output as (
    select 0 as section_order, 'run' as section, null::text as department, null::text as lead_group,
           null::text as comparison_group, null::text as units, null::bigint as n,
           null::numeric as actual_calls, null::numeric as baseline_calls, null::numeric as adjusted_calls,
           null::numeric as baseline_mean_abs_error, null::numeric as adjusted_mean_abs_error,
           null::numeric as baseline_bias, null::numeric as adjusted_bias,
           null::numeric as baseline_wape_pct, null::numeric as adjusted_wape_pct,
           'department level, 2026, observed weather; run on ' || current_date
           || '; forecast days {{ backtest_start_date }} to ' || string_agg(department || ' ' || last_complete_date, ', ' order by department)
           || '; ' || (select count(distinct issue_date) from issue where not is_current_check) || ' issue dates' as note
    from last_day
    union all
    select 1, 'check', department, null, 'baseline at the current issue date equals mart_outlook_department_hourly',
           'hours', n_hours, null, null, null, null, null, null, null, null, null,
           case when n_different = 0 then 'pass, largest difference ' || max_difference
                else 'fail: ' || n_different || ' hours differ' end
    from current_check
    union all
    select 1, 'check', 'Police', null, 'Police adjusted equals baseline', 'hours',
           count(*), null, null, null, null, null, null, null, null, null,
           case when count(*) filter (where adjusted_calls <> baseline_calls or is_adjusted) = 0 then 'pass'
                else 'fail: ' || count(*) filter (where adjusted_calls <> baseline_calls or is_adjusted) || ' hours differ' end
    from hour_result
    where department = 'Police'
    union all
    select 1, 'check', null, null, 'hours without observed weather (not adjusted)', 'hours',
           count(*), null, null, null, null, null, null, null, null, null,
           case when count(*) = 0 then 'none' else 'these hours stay at baseline' end
    from hour_result
    where rain_class is null or gust_class is null
    union all
    select case section when 'day level' then 2 else 3 end, section, department, lead_group,
           comparison_group, units, n,
           round(actual_calls, 1), round(baseline_calls, 1), round(adjusted_calls, 1),
           round(baseline_mean_abs_error, 3), round(adjusted_mean_abs_error, 3),
           round(baseline_bias, 3), round(adjusted_bias, 3),
           round(baseline_wape_pct, 2), round(adjusted_wape_pct, 2),
           case when adjusted_mean_abs_error < baseline_mean_abs_error - {{ tolerance }} then 'adjusted closer'
                when adjusted_mean_abs_error > baseline_mean_abs_error + {{ tolerance }} then 'baseline closer'
                else 'same' end
    from error_summary
)

select section, department, lead_group, comparison_group, units, n,
       actual_calls, baseline_calls, adjusted_calls,
       baseline_mean_abs_error, adjusted_mean_abs_error,
       baseline_bias, adjusted_bias,
       baseline_wape_pct, adjusted_wape_pct, note
from output
order by section_order, department nulls first, lead_group, comparison_group
