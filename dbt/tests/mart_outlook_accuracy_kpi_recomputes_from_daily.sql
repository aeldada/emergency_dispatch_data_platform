-- Every KPI row equals a recomputation from the window rows of mart_outlook_accuracy_daily:
-- day counts, actual sum, WAPE and bias for the new and the legacy forecast, and for the
-- weather-adjusted value on its days (adjusted and baseline on the same days, weather days,
-- label from var weather_adjustment_min_weather_days). Passes with 0 rows.
{%- set tol = var('decimal_comparison_tolerance') %}
with window_rows as (
    select * from {{ ref('mart_outlook_accuracy_daily') }} where in_headline_window
),

recomputed as (
    select department, 'lead day' as breakdown, lead_day,
           count(*) as days_scored, sum(actual_calls) as actual_calls,
           100 * sum(abs_error_calls) / nullif(sum(actual_calls), 0) as wape_pct,
           100 * sum(error_calls) / nullif(sum(actual_calls), 0) as bias_pct,
           100 * sum(legacy_abs_error_calls) / nullif(sum(actual_calls), 0) as legacy_wape_pct,
           100 * sum(legacy_error_calls) / nullif(sum(actual_calls), 0) as legacy_bias_pct,
           count(*) filter (where is_adjusted_scored) as adjusted_days_scored,
           count(*) filter (where is_adjusted_scored and has_weather_adjustment) as weather_days_scored,
           100 * sum(adjusted_abs_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0) as adjusted_wape_pct,
           100 * sum(adjusted_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0) as adjusted_bias_pct,
           100 * sum(abs_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0) as baseline_wape_pct_same_days
    from window_rows group by 1, 2, 3
    union all
    select department, 'all lead days', null::integer,
           count(*), sum(actual_calls),
           100 * sum(abs_error_calls) / nullif(sum(actual_calls), 0),
           100 * sum(error_calls) / nullif(sum(actual_calls), 0),
           100 * sum(legacy_abs_error_calls) / nullif(sum(actual_calls), 0),
           100 * sum(legacy_error_calls) / nullif(sum(actual_calls), 0),
           count(*) filter (where is_adjusted_scored),
           count(*) filter (where is_adjusted_scored and has_weather_adjustment),
           100 * sum(adjusted_abs_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0),
           100 * sum(adjusted_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0),
           100 * sum(abs_error_calls) filter (where is_adjusted_scored)
               / nullif(sum(actual_calls) filter (where is_adjusted_scored), 0)
    from window_rows group by 1, 2, 3
)

select k.department, k.breakdown, k.lead_day
from {{ ref('mart_outlook_accuracy_kpi') }} as k
left join recomputed as r
    on r.department = k.department
   and r.breakdown = k.breakdown
   and r.lead_day is not distinct from k.lead_day
where k.days_scored <> coalesce(r.days_scored, 0)
   or k.actual_calls is distinct from r.actual_calls
   or (k.wape_pct is null) <> (r.wape_pct is null)
   or abs(k.wape_pct - r.wape_pct) > {{ tol }}
   or abs(k.bias_pct - r.bias_pct) > {{ tol }}
   or abs(k.legacy_wape_pct - r.legacy_wape_pct) > {{ tol }}
   or abs(k.legacy_bias_pct - r.legacy_bias_pct) > {{ tol }}
   or abs(k.wape_difference_pct_points - (r.wape_pct - r.legacy_wape_pct)) > {{ tol }}
   or k.adjusted_days_scored <> coalesce(r.adjusted_days_scored, 0)
   or k.weather_days_scored <> coalesce(r.weather_days_scored, 0)
   or (k.adjusted_wape_pct is null) <> (r.adjusted_wape_pct is null)
   or abs(k.adjusted_wape_pct - r.adjusted_wape_pct) > {{ tol }}
   or abs(k.adjusted_bias_pct - r.adjusted_bias_pct) > {{ tol }}
   or abs(k.baseline_wape_pct_same_days - r.baseline_wape_pct_same_days) > {{ tol }}
   or k.adjusted_label <> case when coalesce(r.weather_days_scored, 0) >= {{ var('weather_adjustment_min_weather_days') }}
                               then 'evaluated' else 'experimental' end
