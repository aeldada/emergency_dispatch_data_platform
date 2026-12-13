{#
  marts.mart_outlook_accuracy_kpi: accuracy of the department outlook and of the legacy
  52-week value over the headline window, one row per department and lead day (1-7) plus
  one row per department for all lead days together.

  Input: mart_outlook_accuracy_daily, rows in the headline window only (scored days of the
  latest accuracy_window_issue_dates issue dates per department and lead day). The windows
  of the lead days differ; the all-lead-days row adds up the seven windows.
    wape_pct   100 x sum |forecast - actual| / sum actual
    bias_pct   100 x sum (forecast - actual) / sum actual
  Same formulas for the legacy value, on the same days. Days with 0 actual calls stay in
  the sums. days_excluded: rows of the department and lead day with an exclusion reason,
  from the window's first issue date on (all issue dates while the window is empty).
  window_status: full, or filling with the number of issue dates so far.

  Weather-adjusted value (experimental), on the window days that have an adjusted value
  (is_adjusted_scored):
    adjusted_wape_pct / adjusted_bias_pct     same formulas for the adjusted value
    baseline_wape_pct_same_days               the baseline on exactly those days
    weather_days_scored                       of those days, the ones with a weather
                                              effect in at least one hour
    adjusted_label                            'experimental' while weather_days_scored is
                                              below var weather_adjustment_min_weather_days,
                                              then 'evaluated'

  A table, not a view: dbt drops a replaced table with cascade, which would drop a view
  reading it. It is built after mart_outlook_accuracy_daily in the same run.
#}

{%- set window_issue_dates = var('accuracy_window_issue_dates') -%}
{%- set min_weather_days = var('weather_adjustment_min_weather_days') -%}
{%- set exclusion_reasons = ['clock-change day', 'source outage day', 'incomplete day'] -%}

with daily as (

    select * from {{ ref('mart_outlook_accuracy_daily') }}

),

grid as (

    select d.department, l.lead_day
    from (select distinct department from daily) as d
    cross join generate_series(1, 7) as l(lead_day)

),

per_lead as (

    select
        g.department,
        g.lead_day,
        count(w.issue_date)                                              as issue_dates_in_window,
        min(w.issue_date)                                                as first_issue_date,
        max(w.issue_date)                                                as last_issue_date,
        count(w.issue_date)                                              as days_scored,
        sum(w.actual_calls)                                              as actual_calls,
        sum(w.forecast_calls)                                            as forecast_calls,
        sum(w.legacy_forecast_calls)                                     as legacy_forecast_calls,
        sum(w.error_calls)                                               as error_calls,
        sum(w.abs_error_calls)                                           as abs_error_calls,
        sum(w.legacy_error_calls)                                        as legacy_error_calls,
        sum(w.legacy_abs_error_calls)                                    as legacy_abs_error_calls,
        count(*) filter (where w.is_adjusted_scored)                     as adjusted_days_scored,
        count(*) filter (where w.is_adjusted_scored and w.has_weather_adjustment)
                                                                         as weather_days_scored,
        sum(w.actual_calls) filter (where w.is_adjusted_scored)          as adjusted_actual_calls,
        sum(w.adjusted_forecast_calls) filter (where w.is_adjusted_scored)
                                                                         as adjusted_forecast_calls,
        sum(w.adjusted_error_calls) filter (where w.is_adjusted_scored)  as adjusted_error_calls,
        sum(w.adjusted_abs_error_calls) filter (where w.is_adjusted_scored)
                                                                         as adjusted_abs_error_calls,
        sum(w.abs_error_calls) filter (where w.is_adjusted_scored)       as baseline_abs_error_calls_same_days
    from grid as g
    left join daily as w
        on w.department = g.department
       and w.lead_day = g.lead_day
       and w.in_headline_window
    group by 1, 2

),

excluded as (

    select p.department, p.lead_day, count(d.issue_date) as days_excluded
    from per_lead as p
    left join daily as d
        on d.department = p.department
       and d.lead_day = p.lead_day
       and d.score_status in ('{{ exclusion_reasons | join("', '") }}')
       and d.issue_date >= coalesce(p.first_issue_date, '-infinity'::date)
    group by 1, 2

),

lead_rows as (

    select
        p.department,
        'lead day'                                                       as breakdown,
        p.lead_day,
        p.issue_dates_in_window,
        p.first_issue_date,
        p.last_issue_date,
        p.days_scored,
        e.days_excluded,
        p.actual_calls,
        p.forecast_calls,
        p.legacy_forecast_calls,
        p.error_calls,
        p.abs_error_calls,
        p.legacy_error_calls,
        p.legacy_abs_error_calls,
        p.adjusted_days_scored,
        p.weather_days_scored,
        p.adjusted_actual_calls,
        p.adjusted_forecast_calls,
        p.adjusted_error_calls,
        p.adjusted_abs_error_calls,
        p.baseline_abs_error_calls_same_days,
        case when p.issue_dates_in_window >= {{ window_issue_dates }} then 'full'
             else 'filling, ' || p.issue_dates_in_window || ' of {{ window_issue_dates }}' end
                                                                         as window_status
    from per_lead as p
    join excluded as e using (department, lead_day)

),

all_rows as (

    select
        department,
        'all lead days'                                                  as breakdown,
        null::integer                                                    as lead_day,
        null::bigint                                                     as issue_dates_in_window,
        min(first_issue_date)                                            as first_issue_date,
        max(last_issue_date)                                             as last_issue_date,
        sum(days_scored)                                                 as days_scored,
        sum(days_excluded)                                               as days_excluded,
        sum(actual_calls)                                                as actual_calls,
        sum(forecast_calls)                                              as forecast_calls,
        sum(legacy_forecast_calls)                                       as legacy_forecast_calls,
        sum(error_calls)                                                 as error_calls,
        sum(abs_error_calls)                                             as abs_error_calls,
        sum(legacy_error_calls)                                          as legacy_error_calls,
        sum(legacy_abs_error_calls)                                      as legacy_abs_error_calls,
        sum(adjusted_days_scored)                                        as adjusted_days_scored,
        sum(weather_days_scored)                                         as weather_days_scored,
        sum(adjusted_actual_calls)                                       as adjusted_actual_calls,
        sum(adjusted_forecast_calls)                                     as adjusted_forecast_calls,
        sum(adjusted_error_calls)                                        as adjusted_error_calls,
        sum(adjusted_abs_error_calls)                                    as adjusted_abs_error_calls,
        sum(baseline_abs_error_calls_same_days)                          as baseline_abs_error_calls_same_days,
        case when bool_and(window_status = 'full') then 'full'
             else 'filling, ' || count(*) filter (where window_status = 'full') || ' of 7 lead days full' end
                                                                         as window_status
    from lead_rows
    group by 1

),

combined as (

    select * from lead_rows
    union all
    select * from all_rows

)

select
    department::text                                                     as department,
    breakdown::text                                                      as breakdown,
    lead_day::integer                                                    as lead_day,
    issue_dates_in_window::integer                                       as issue_dates_in_window,
    first_issue_date::date                                               as first_issue_date,
    last_issue_date::date                                                as last_issue_date,
    days_scored::integer                                                 as days_scored,
    days_excluded::integer                                               as days_excluded,
    actual_calls::numeric                                                as actual_calls,
    forecast_calls::numeric                                              as forecast_calls,
    legacy_forecast_calls::numeric                                       as legacy_forecast_calls,
    (100 * abs_error_calls / nullif(actual_calls, 0))::numeric           as wape_pct,
    (100 * error_calls / nullif(actual_calls, 0))::numeric               as bias_pct,
    (100 * legacy_abs_error_calls / nullif(actual_calls, 0))::numeric    as legacy_wape_pct,
    (100 * legacy_error_calls / nullif(actual_calls, 0))::numeric        as legacy_bias_pct,
    (100 * (abs_error_calls - legacy_abs_error_calls) / nullif(actual_calls, 0))::numeric
                                                                         as wape_difference_pct_points,
    window_status::text                                                  as window_status,
    adjusted_days_scored::integer                                        as adjusted_days_scored,
    weather_days_scored::integer                                         as weather_days_scored,
    adjusted_forecast_calls::numeric                                     as adjusted_forecast_calls,
    (100 * adjusted_abs_error_calls / nullif(adjusted_actual_calls, 0))::numeric
                                                                         as adjusted_wape_pct,
    (100 * adjusted_error_calls / nullif(adjusted_actual_calls, 0))::numeric
                                                                         as adjusted_bias_pct,
    (100 * baseline_abs_error_calls_same_days / nullif(adjusted_actual_calls, 0))::numeric
                                                                         as baseline_wape_pct_same_days,
    (case when weather_days_scored >= {{ min_weather_days }} then 'evaluated'
          else 'experimental' end)::text                                 as adjusted_label
from combined
