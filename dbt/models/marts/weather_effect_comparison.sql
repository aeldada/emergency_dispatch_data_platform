{#
  marts.weather_effect_comparison — REPORT ONLY (owner decisions G2b, G3, G4). Recomputes
  every row of the seed weather_impact with the P20/P21 method on pipeline data and shows
  it next to the decided seed values. It never feeds mart_weather_impact or the dashboard
  values; differences are findings for the owner.

  Method, as in p20_rerun.py / w_analysis.py (WEATHER_TESTS.md):
    grid      local hours 2024-01-01 00:00 → 2025-12-31 23:00 from dim_time; the repeated
              November local hour is skipped (both UTC hours), as P20/P21 drop it
    weather   fct_weather_hour (precipitation of h+1, gusts of h); class by range on the
              class dim; P21 advisory rows (includes_higher_classes) = advisory + warning
    counts    fire/EMS calls per hour from fct_fire_call (one row per call, = P20/P21's
              unit_sequence_in_call_dispatch = 1); zero-call hours included
                department = all calls of the department
                service    = calls whose dim_service.service_name = target
                call_type  = calls whose silver.fire_ems_call.call_type = target
                             (joined on call_number; no change to fct_fire_call)
    baseline  mean calls per ISO weekday + local hour + month over the baseline years
    effect    (Σactual / Σexpected in class hours) ÷ (Σactual / Σexpected in other hours) − 1
    periods   full = baseline and measurement 2024-2025; out of sample = baseline 2024,
              measurement 2025
    outcome   "used" if |full| >= 5 % AND out of sample has the same sign and |oos| >= 5 %;
              a class with < 50 hours in 2024-2025 is "too rare to measure"
#}

{%- set first_local = '2024-01-01' %}
{%- set end_local = '2026-01-01' %}
{%- set oos_baseline_year = 2024 %}
{%- set oos_measured_year = 2025 %}
{%- set effect_threshold_pct = 5 %}
{%- set minimum_class_hours = 50 %}

with target as (
    select
        i.*,
        row_number() over (order by i.source_test, i.factor, i.class, i.target_level, i.target_name)
            as row_order
    from {{ ref('weather_impact') }} i
),

weather_class as (
    select 'rain' as factor, rain_class as class, lower_mm as lower_bound, upper_mm as upper_bound,
           lower_is_inclusive, upper_is_inclusive
    from {{ ref('dim_rain_class') }}
    union all
    select 'gust', gust_class, lower_kmh, upper_kmh, lower_is_inclusive, upper_is_inclusive
    from {{ ref('dim_gust_class') }}
),

grid as (
    select
        d.hour_utc, d.year, d.weekday_number, d.hour_of_day, d.month,
        w.precipitation_mm, w.wind_gusts_10m_kmh
    from {{ ref('dim_time') }} d
    join {{ ref('fct_weather_hour') }} w using (hour_utc)
    where d.hour_local >= '{{ first_local }}'::timestamp
      and d.hour_local <  '{{ end_local }}'::timestamp
      and not d.is_repeated_fallback_hour
),

call_in_grid as (
    select f.hour_utc, f.department, s.service_name, c.call_type
    from {{ ref('fct_fire_call') }} f
    join grid g using (hour_utc)
    join {{ ref('dim_service') }} s
      on s.department = f.department and s.source_value = f.service_source_value
    join {{ ref('fire_ems_call') }} c on c.call_number = f.call_number
),

target_hour as (
    -- one row per target and grid hour: calls (0 when none) and whether the hour is in the class
    select
        t.row_order, g.hour_utc, g.year, g.weekday_number, g.hour_of_day, g.month,
        {{ in_class_range(
            "case t.factor when 'rain' then g.precipitation_mm else g.wind_gusts_10m_kmh end",
            'wc.lower_bound', 'wc.upper_bound', 'wc.lower_is_inclusive', 'wc.upper_is_inclusive',
            't.includes_higher_classes') }}                          as is_class_hour,
        coalesce(n.calls, 0)                                        as calls
    from target t
    join weather_class wc on wc.factor = t.factor and wc.class = t.class
    cross join grid g
    left join (
        select t2.row_order, ci.hour_utc, count(*) as calls
        from target t2
        join call_in_grid ci
          on case t2.target_level
                 when 'department' then ci.department = t2.target_name
                 when 'service'    then ci.service_name = t2.target_name
                 when 'call_type'  then ci.call_type = t2.target_name
             end
        group by t2.row_order, ci.hour_utc
    ) n on n.row_order = t.row_order and n.hour_utc = g.hour_utc
),

baseline as (
    -- expected calls per target, period and weekday + hour + month
    select row_order, 'full' as period, weekday_number, hour_of_day, month, avg(calls) as expected
    from target_hour
    group by row_order, weekday_number, hour_of_day, month
    union all
    select row_order, 'out_of_sample', weekday_number, hour_of_day, month, avg(calls)
    from target_hour
    where year = {{ oos_baseline_year }}
    group by row_order, weekday_number, hour_of_day, month
),

measured as (
    select
        th.row_order, b.period,
        sum(th.calls)    filter (where th.is_class_hour)     as actual_class,
        sum(b.expected)  filter (where th.is_class_hour)     as expected_class,
        sum(th.calls)    filter (where not th.is_class_hour) as actual_other,
        sum(b.expected)  filter (where not th.is_class_hour) as expected_other
    from target_hour th
    join baseline b
      on b.row_order = th.row_order
     and b.weekday_number = th.weekday_number and b.hour_of_day = th.hour_of_day
     and b.month = th.month
     and (b.period = 'full' or th.year = {{ oos_measured_year }})
    group by th.row_order, b.period
),

effect as (
    select
        row_order,
        max(case when period = 'full' then
            round(((actual_class / nullif(expected_class, 0))
                   / nullif(actual_other / nullif(expected_other, 0), 0) - 1) * 100, 2) end)
            as recomputed_effect_full_pct,
        max(case when period = 'out_of_sample' then
            round(((actual_class / nullif(expected_class, 0))
                   / nullif(actual_other / nullif(expected_other, 0), 0) - 1) * 100, 2) end)
            as recomputed_effect_out_of_sample_pct
    from measured
    group by row_order
),

class_hours as (
    select row_order,
           count(*) filter (where is_class_hour)                                  as recomputed_class_hours_2024_2025,
           count(*) filter (where is_class_hour and year = {{ oos_measured_year }}) as recomputed_class_hours_2025
    from target_hour
    group by row_order
),

result as (
    select
        t.*, e.recomputed_effect_full_pct, e.recomputed_effect_out_of_sample_pct,
        h.recomputed_class_hours_2024_2025, h.recomputed_class_hours_2025
    from target t
    join effect e using (row_order)
    join class_hours h using (row_order)
)

select
    target_level::text                                                as target_level,
    target_name::text                                                 as target_name,
    parent_service::text                                              as parent_service,
    factor::text                                                      as factor,
    class::text                                                       as class,
    includes_higher_classes::boolean                                  as includes_higher_classes,
    source_test::text                                                 as source_test,

    -- decided (seed) vs recomputed effects, %
    effect_full_pct::numeric                                          as seed_effect_full_pct,
    recomputed_effect_full_pct::numeric                               as recomputed_effect_full_pct,
    (recomputed_effect_full_pct - effect_full_pct)::numeric           as effect_full_difference_pct_points,
    effect_out_of_sample_pct::numeric                                 as seed_effect_out_of_sample_pct,
    recomputed_effect_out_of_sample_pct::numeric                      as recomputed_effect_out_of_sample_pct,
    (recomputed_effect_out_of_sample_pct - effect_out_of_sample_pct)::numeric
                                                                      as effect_out_of_sample_difference_pct_points,

    -- outcomes by the pre-set rule
    case
        when abs(effect_full_pct) >= {{ effect_threshold_pct }}
         and abs(effect_out_of_sample_pct) >= {{ effect_threshold_pct }}
         and sign(effect_full_pct) = sign(effect_out_of_sample_pct)
        then 'used (' || case when effect_full_pct > 0 then 'increase' else 'decrease' end || ')'
        else 'no stable effect'
    end::text                                                         as seed_outcome,
    case
        when recomputed_class_hours_2024_2025 < {{ minimum_class_hours }} then 'too rare to measure'
        when abs(recomputed_effect_full_pct) >= {{ effect_threshold_pct }}
         and abs(recomputed_effect_out_of_sample_pct) >= {{ effect_threshold_pct }}
         and sign(recomputed_effect_full_pct) = sign(recomputed_effect_out_of_sample_pct)
        then 'used (' || case when recomputed_effect_full_pct > 0 then 'increase' else 'decrease' end || ')'
        else 'no stable effect'
    end::text                                                         as recomputed_outcome,

    -- class hours vs P20/P21 (G3)
    class_hours_2024_2025::integer                                    as reference_class_hours_2024_2025,
    recomputed_class_hours_2024_2025::integer                         as recomputed_class_hours_2024_2025,
    recomputed_class_hours_2025::integer                              as recomputed_class_hours_2025,
    (recomputed_class_hours_2024_2025 - class_hours_2024_2025)::integer
                                                                      as class_hours_difference,
    round((recomputed_class_hours_2024_2025 - class_hours_2024_2025) * 100.0
          / class_hours_2024_2025, 2)::numeric                        as class_hours_difference_pct,
    (abs(recomputed_class_hours_2024_2025 - class_hours_2024_2025) * 100.0
          / class_hours_2024_2025 > {{ var('weather_class_hours_warning_pct') }})::boolean
                                                                      as class_hours_warning
from result
order by row_order
