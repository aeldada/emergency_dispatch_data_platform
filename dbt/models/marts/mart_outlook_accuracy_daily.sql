{#
  marts.mart_outlook_accuracy_daily: the stored department outlook against the actual
  calls, one row per department x issue date x forecast date (7 rows per snapshot of
  ops.outlook_forecast_history, lead days 1-7), also before the forecast day has an actual.

  forecast_calls          sum of the snapshot's hourly expected_calls on the forecast day
                          (23, 24 or 25 hours)
  legacy_forecast_calls   sum of the hourly legacy 52-week values; null when any hour of the
                          day has no legacy value
  actual_calls            outlook_department_input_days.day_calls, the same definition the
                          outlook is built from; null while the forecast day is after the
                          department's last complete day
  adjusted_forecast_calls sum of the hourly weather-adjusted values (experimental); null
                          when any hour of the day has none (history rows without
                          adjusted values)
  error = forecast - actual; percentages are null when the actual is 0 or missing (the day
  still counts in the sums of the KPI table). The adjusted errors follow the same formulas.
  is_adjusted_scored: the day is scored and has an adjusted value. has_weather_adjustment:
  at least one hour of the day had a weather effect (a weather day); null without an
  adjusted value. score_status and the headline window are those of the baseline; the
  adjusted value is compared with the baseline on the scored days that have both.

  score_status, the first that applies:
    no actual yet              the forecast day is not complete yet
    <exclusion reason>         clock-change day, source outage day or incomplete day, from
                               outlook_department_input_days
    legacy forecast missing    no legacy value for the day: new and legacy are compared on
                               the same days only
    scored
  The table is rebuilt on every run from the current input days, so late-arriving data can
  change an actual, and with it an exclusion reason, of a day scored earlier.

  Headline window: per department and lead day, the latest accuracy_window_issue_dates issue
  dates with a scored day (headline_rank 1 = latest). The windows of the lead days differ:
  lead day 1 reaches the newest issue dates, lead day 7 ends six issue dates earlier.
#}

{%- set window_issue_dates = var('accuracy_window_issue_dates') -%}

with daily_forecast as (

    select
        department,
        issue_date,
        forecast_date,
        min(lead_day)                                                    as lead_day,
        count(*)                                                         as forecast_hours,
        sum(expected_calls)                                              as forecast_calls,
        case when count(legacy_52_week_hour_of_week_mean_calls) = count(*)
             then sum(legacy_52_week_hour_of_week_mean_calls) end        as legacy_forecast_calls,
        case when count(adjusted_expected_calls) = count(*)
             then sum(adjusted_expected_calls) end                       as adjusted_forecast_calls,
        case when count(adjusted_expected_calls) = count(*)
             then count(weather_effect_pct) end                          as weather_adjusted_hours,
        min(run_id)                                                      as run_id,
        min(snapshot_at_utc)                                             as snapshot_at_utc
    from {{ ref('outlook_forecast_history') }}
    group by 1, 2, 3

),

with_actual as (

    select
        f.*,
        d.day_calls::numeric                                             as actual_calls,
        d.exclusion_reason,
        cal.holiday_name,
        coalesce(cal.holiday_group, 'normal day')                        as day_type,
        case
            when d.date_local is null then 'no actual yet'
            when d.exclusion_reason is not null then d.exclusion_reason
            when f.legacy_forecast_calls is null then 'legacy forecast missing'
            else 'scored'
        end                                                              as score_status
    from daily_forecast as f
    left join {{ ref('outlook_department_input_days') }} as d
        on d.department = f.department
       and d.date_local = f.forecast_date
    left join {{ ref('outlook_holiday_calendar') }} as cal
        on cal.date_local = f.forecast_date

),

ranked as (

    select
        w.*,
        case when score_status = 'scored'
             then row_number() over (partition by department, lead_day, score_status = 'scored'
                                     order by issue_date desc) end      as headline_rank
    from with_actual as w

)

select
    department::text                                                     as department,
    issue_date::date                                                     as issue_date,
    forecast_date::date                                                  as forecast_date,
    lead_day::integer                                                    as lead_day,
    forecast_hours::integer                                              as forecast_hours,
    forecast_calls::numeric                                              as forecast_calls,
    legacy_forecast_calls::numeric                                       as legacy_forecast_calls,
    actual_calls::numeric                                                as actual_calls,
    (forecast_calls - actual_calls)::numeric                             as error_calls,
    abs(forecast_calls - actual_calls)::numeric                          as abs_error_calls,
    (100 * (forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as error_pct,
    (100 * abs(forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as abs_error_pct,
    (legacy_forecast_calls - actual_calls)::numeric                      as legacy_error_calls,
    abs(legacy_forecast_calls - actual_calls)::numeric                   as legacy_abs_error_calls,
    (100 * (legacy_forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as legacy_error_pct,
    (100 * abs(legacy_forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as legacy_abs_error_pct,
    adjusted_forecast_calls::numeric                                     as adjusted_forecast_calls,
    (adjusted_forecast_calls - actual_calls)::numeric                    as adjusted_error_calls,
    abs(adjusted_forecast_calls - actual_calls)::numeric                 as adjusted_abs_error_calls,
    (100 * (adjusted_forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as adjusted_error_pct,
    (100 * abs(adjusted_forecast_calls - actual_calls) / nullif(actual_calls, 0))::numeric
                                                                         as adjusted_abs_error_pct,
    weather_adjusted_hours::integer                                      as weather_adjusted_hours,
    (weather_adjusted_hours > 0)::boolean                                as has_weather_adjustment,
    (score_status = 'scored' and adjusted_forecast_calls is not null)::boolean
                                                                         as is_adjusted_scored,
    day_type::text                                                       as day_type,
    holiday_name::text                                                   as holiday_name,
    exclusion_reason::text                                               as exclusion_reason,
    score_status::text                                                   as score_status,
    (score_status = 'scored')::boolean                                   as is_scored,
    headline_rank::integer                                               as headline_rank,
    coalesce(headline_rank <= {{ window_issue_dates }}, false)::boolean  as in_headline_window,
    run_id::text                                                         as run_id,
    snapshot_at_utc::timestamptz                                         as snapshot_at_utc
from ranked
