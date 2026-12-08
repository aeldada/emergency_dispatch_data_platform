{#
  Backtest of the weather adjustment of the outlook, on observed 2026 weather.
  Run on demand; not part of the build and not stored:
      bin/dbt.sh compile --select outlook_weather_backtest
  then run the compiled file dbt/target/compiled/emergency_dispatch/analyses/
  outlook_weather_backtest.sql with psql. Needs weather_effect_selection in the warehouse.

  Period: from backtest_start_date to the last complete day of both departments (the day
  before each department's newest day in mart_demand_hourly, the earlier of the two).
  Baseline: the hour-of-week average per service, citywide, over the fixed training years
  2024-2025, computed as in mart_outlook_hourly (hours from the service's first call on,
  hours without calls count as 0, summed over the areas of dim_area).
  Adjusted: baseline x (1 + selected_effect_pct / 100), with the effect from
  weather_effect_selection for the service and the observed rain and gust class of the
  hour in fct_weather_hour (precipitation of the value labelled h+1, gusts of h).
  Errors: forecast minus actual demand calls. Day level: one value per day and service;
  a weather day is a day with at least one adjusted hour for that service. Hour level:
  the adjusted hours only.

  Limitation: observed weather acts like a perfect forecast, so the benefit with real
  forecasts can be smaller.

  Output: one row per section and group. Sections: run, check, day level, flagged hour
  level. Checks: the backtest baseline equals the Citywide rows of mart_outlook_hourly
  per hour of week (not comparable with the recent-weeks window, see below), and the
  number of hours without observed weather.

  Evaluates the fixed-years baseline (mean per hour of week over two complete calendar
  years). mart_outlook_hourly uses a recent-weeks window, so the check against the mart
  reports "not comparable".
#}

{%- set training_start_year = 2024 -%}
{%- set training_end_year = 2025 -%}
{%- set backtest_start_date = '2026-01-01' -%}
{%- set tolerance = var('decimal_comparison_tolerance') -%}

with services as (
    select s.department, s.source_value as service_source_value, s.service_name,
           f.first_call_hour_utc
    from {{ ref('dim_service') }} s
    join (
        select department, service_source_value, min(hour_utc) as first_call_hour_utc
        from {{ ref('mart_demand_hourly') }}
        where demand_calls > 0
        group by 1, 2
    ) f on f.department = s.department and f.service_source_value = s.source_value
),

training_hours as (
    select hour_utc, hour_of_week
    from {{ ref('dim_time') }}
    where year between {{ training_start_year }} and {{ training_end_year }}
),

eligible_hours as (
    select s.department, s.service_source_value, th.hour_of_week, count(*) as n_hours
    from services s
    join training_hours th on th.hour_utc >= s.first_call_hour_utc
    group by 1, 2, 3
),

training_calls as (
    select m.department, m.service_source_value, th.hour_of_week,
           sum(m.demand_calls) as calls
    from {{ ref('mart_demand_hourly') }} m
    join training_hours th on th.hour_utc = m.hour_utc
    join services s on s.department = m.department
                   and s.service_source_value = m.service_source_value
    join {{ ref('dim_area') }} a on a.area = m.area
    where m.hour_utc >= s.first_call_hour_utc
    group by 1, 2, 3
),

slot_average as (
    select e.department, e.service_source_value, e.hour_of_week,
           coalesce(c.calls, 0)::numeric / e.n_hours as baseline_calls
    from eligible_hours e
    left join training_calls c on c.department = e.department
                              and c.service_source_value = e.service_source_value
                              and c.hour_of_week = e.hour_of_week
),

period as (
    select date '{{ backtest_start_date }}' as start_date,
           min(newest_date) - 1             as end_date
    from (
        select department, max(date_local) as newest_date
        from {{ ref('mart_demand_hourly') }}
        group by department
    ) d
),

hour_service as (
    select t.hour_utc, t.date_local, t.hour_of_week,
           s.department, s.service_source_value, s.service_name,
           sa.baseline_calls, w.rain_class, w.gust_class
    from {{ ref('dim_time') }} t
    cross join period p
    join services s on t.hour_utc >= s.first_call_hour_utc
    join slot_average sa on sa.department = s.department
                        and sa.service_source_value = s.service_source_value
                        and sa.hour_of_week = t.hour_of_week
    left join {{ ref('fct_weather_hour') }} w on w.hour_utc = t.hour_utc
    where t.date_local between p.start_date and p.end_date
),

actual_hour as (
    select m.hour_utc, m.department, m.service_source_value, sum(m.demand_calls) as calls
    from {{ ref('mart_demand_hourly') }} m
    cross join period p
    where m.date_local between p.start_date and p.end_date
    group by 1, 2, 3
),

hour_result as (
    select
        h.*,
        coalesce(a.calls, 0)                                                as actual_calls,
        e.selected_effect_pct,
        h.baseline_calls * (1 + coalesce(e.selected_effect_pct, 0) / 100)   as adjusted_calls,
        e.selected_effect_pct is not null                                   as is_adjusted
    from hour_service h
    left join {{ ref('weather_effect_selection') }} e
      on e.department = h.department
     and e.service_source_value = h.service_source_value
     and e.rain_class = h.rain_class
     and e.gust_class = h.gust_class
    left join actual_hour a
      on a.hour_utc = h.hour_utc
     and a.department = h.department
     and a.service_source_value = h.service_source_value
),

day_result as (
    select date_local, department, service_source_value, service_name,
           sum(actual_calls)                      as actual_calls,
           sum(baseline_calls)                    as baseline_calls,
           sum(adjusted_calls)                    as adjusted_calls,
           bool_or(is_adjusted)                   as is_weather_day
    from hour_result
    group by 1, 2, 3, 4
),

compared as (
    -- one row per compared unit: service-days, and adjusted service-hours
    select 'day level' as section, department, service_name,
           case when is_weather_day then 'weather days' else 'other days' end as comparison_group,
           'days' as units, actual_calls, baseline_calls, adjusted_calls
    from day_result
    union all
    select 'flagged hour level', department, service_name, 'adjusted hours', 'hours',
           actual_calls, baseline_calls, adjusted_calls
    from hour_result
    where is_adjusted
),

compared_with_all as (
    select * from compared
    union all
    select section, 'All', 'All services', comparison_group, units,
           actual_calls, baseline_calls, adjusted_calls
    from compared
),

error_summary as (
    select
        section, department, service_name, comparison_group, units,
        count(*)                                                       as n,
        sum(actual_calls)                                              as actual_calls,
        sum(baseline_calls)                                            as baseline_calls,
        sum(adjusted_calls)                                            as adjusted_calls,
        avg(abs(baseline_calls - actual_calls))                        as baseline_mean_abs_error,
        avg(abs(adjusted_calls - actual_calls))                        as adjusted_mean_abs_error,
        avg(baseline_calls - actual_calls)                             as baseline_bias,
        avg(adjusted_calls - actual_calls)                             as adjusted_bias,
        100 * sum(abs(baseline_calls - actual_calls)) / nullif(sum(actual_calls), 0)
                                                                       as baseline_abs_error_pct,
        100 * sum(abs(adjusted_calls - actual_calls)) / nullif(sum(actual_calls), 0)
                                                                       as adjusted_abs_error_pct
    from compared_with_all
    group by 1, 2, 3, 4, 5
),

outlook_citywide_slot as (
    select distinct department, service_source_value, hour_of_week, expected_calls,
           window_start_date, window_end_date
    from {{ ref('mart_outlook_hourly') }}
    where area = 'Citywide'
),

baseline_check as (
    select
        count(*)                                                                    as n_slots,
        count(*) filter (where abs(o.expected_calls - sa.baseline_calls) > {{ tolerance }}
                            or sa.baseline_calls is null)                           as n_different,
        false                                                                       as is_comparable,
        min(o.window_start_date) || ' to ' || max(o.window_end_date)                as outlook_window
    from outlook_citywide_slot o
    left join slot_average sa on sa.department = o.department
                             and sa.service_source_value = o.service_source_value
                             and sa.hour_of_week = o.hour_of_week
),

output as (
    select 0 as section_order, 'run' as section, null::text as department, null::text as service_name,
           null::text as comparison_group, null::text as units, null::bigint as n,
           null::numeric as actual_calls, null::numeric as baseline_calls, null::numeric as adjusted_calls,
           null::numeric as baseline_mean_abs_error, null::numeric as adjusted_mean_abs_error,
           null::numeric as baseline_bias, null::numeric as adjusted_bias,
           null::numeric as baseline_abs_error_pct, null::numeric as adjusted_abs_error_pct,
           'run on ' || current_date || ', period ' || p.start_date || ' to ' || p.end_date
           || ', training years {{ training_start_year }}-{{ training_end_year }}' as note
    from period p
    union all
    select 1, 'check', null, null, 'baseline equals mart_outlook_hourly Citywide per hour of week',
           'slots', n_slots, null, null, null, null, null, null, null, null, null,
           case when not is_comparable
                    then 'not comparable: mart_outlook_hourly uses the recent window ' || outlook_window
                when n_different = 0 then 'pass'
                else 'fail: ' || n_different || ' slots differ' end
    from baseline_check
    union all
    select 1, 'check', null, null, 'hours without observed weather (not adjusted)', 'hours',
           count(*), null, null, null, null, null, null, null, null, null,
           case when count(*) = 0 then 'none' else 'these hours stay at baseline' end
    from hour_result
    where rain_class is null or gust_class is null
    union all
    select case section when 'day level' then 2 else 3 end, section, department, service_name,
           comparison_group, units, n,
           round(actual_calls, 1), round(baseline_calls, 1), round(adjusted_calls, 1),
           round(baseline_mean_abs_error, 3), round(adjusted_mean_abs_error, 3),
           round(baseline_bias, 3), round(adjusted_bias, 3),
           round(baseline_abs_error_pct, 2), round(adjusted_abs_error_pct, 2),
           case when adjusted_mean_abs_error < baseline_mean_abs_error - {{ tolerance }} then 'adjusted closer'
                when adjusted_mean_abs_error > baseline_mean_abs_error + {{ tolerance }} then 'baseline closer'
                else 'same' end
    from error_summary
)

select section, department, service_name, comparison_group, units, n,
       actual_calls, baseline_calls, adjusted_calls,
       baseline_mean_abs_error, adjusted_mean_abs_error,
       baseline_bias, adjusted_bias,
       baseline_abs_error_pct, adjusted_abs_error_pct, note
from output
order by section_order, department nulls first, service_name = 'All services', service_name,
         comparison_group
