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

  A table, not a view: dbt drops a replaced table with cascade, which would drop a view
  reading it. It is built after mart_outlook_accuracy_daily in the same run.
#}

{%- set window_issue_dates = var('accuracy_window_issue_dates') -%}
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
        sum(w.legacy_abs_error_calls)                                    as legacy_abs_error_calls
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
    window_status::text                                                  as window_status
from combined
