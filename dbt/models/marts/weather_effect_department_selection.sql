{#
  marts.weather_effect_department_selection: the department-level weather effect applied to
  an hour of the department outlook, for every department and every combination of rain
  class and gust class. One row per department x rain class x gust class.
  mart_outlook_department_hourly joins this table on department and classes.

  Only department effects of mart_weather_impact for the row's own department apply;
  service and call-type effects never do. Per factor (rain, gust), with the shared macros
  of weather_effect_rules.sql (the same rules as weather_effect_selection):
    1. An effect matches the hour's class when it is the same class, or when the effect
       includes higher classes and the hour's class is at or above the effect's class.
    2. Of the effect's full-period and out-of-sample values, the one with the smaller
       absolute value is used, with its sign. Opposite signs: no effect (sign conflict).
  When both factors have an effect, the one with the larger absolute value is applied.

  Limitation: heavy rain is not adjusted. The Fire/EMS rain effect was measured for
  moderate rain only and does not include higher classes; no heavy-rain hour was measured.
  Police has no measured department effect, so every Police row has no effect.
#}

with department as (
    select distinct department
    from {{ ref('dim_service') }}
),

weather_class as (
    select 'rain'::text as factor, rain_class as class, sort_order
    from {{ ref('dim_rain_class') }}
    union all
    select 'gust'::text, gust_class, sort_order
    from {{ ref('dim_gust_class') }}
),

effect as (
    select target_level, target_name, factor, class as effect_class, class_sort_order,
           includes_higher_classes, effect_full_pct, effect_out_of_sample_pct
    from {{ ref('mart_weather_impact') }}
),

department_class as (
    select d.department, c.factor, c.class, c.sort_order
    from department d
    cross join weather_class c
),

department_effect as (
    -- department effects of the row's own department that match the class
    select dc.department, dc.factor, dc.class, e.effect_class,
           {{ weather_effect_has_sign_conflict('e.effect_full_pct', 'e.effect_out_of_sample_pct') }}
                                                                    as has_sign_conflict,
           {{ weather_effect_value('e.effect_full_pct', 'e.effect_out_of_sample_pct') }}
                                                                    as effect_pct,
           {{ weather_effect_value_used('e.effect_full_pct', 'e.effect_out_of_sample_pct') }}
                                                                    as effect_value_used
    from department_class dc
    join effect e
      on e.factor = dc.factor
     and e.target_level = 'department'
     and e.target_name = dc.department
     and {{ weather_effect_class_matches('e.effect_class', 'e.class_sort_order',
                                         'e.includes_higher_classes', 'dc.class', 'dc.sort_order') }}
),

highest_measured_class as (
    select factor, max(class_sort_order) as sort_order
    from effect
    group by factor
),

class_note as (
    -- facts used for the reason when no department effect applies
    select dc.department, dc.factor, dc.class,
           count(e.target_level) > 0                                as is_flagged_class,
           (count(e.target_level) = 0 and dc.sort_order > h.sort_order) is true
                                                                    as is_above_measured_classes
    from department_class dc
    left join effect e
      on e.factor = dc.factor
     and {{ weather_effect_class_matches('e.effect_class', 'e.class_sort_order',
                                         'e.includes_higher_classes', 'dc.class', 'dc.sort_order') }}
    left join highest_measured_class h on h.factor = dc.factor
    group by dc.department, dc.factor, dc.class, dc.sort_order, h.sort_order
),

combination as (
    select d.department, r.class as rain_class, g.class as gust_class
    from department d
    cross join (select class from weather_class where factor = 'rain') r
    cross join (select class from weather_class where factor = 'gust') g
),

joined as (
    select
        c.*,
        rf.effect_pct                             as rain_effect_pct,
        rf.effect_class                           as rain_effect_class,
        rf.effect_value_used                      as rain_effect_value_used,
        coalesce(rf.has_sign_conflict, false)     as rain_has_sign_conflict,
        gf.effect_pct                             as gust_effect_pct,
        gf.effect_class                           as gust_effect_class,
        gf.effect_value_used                      as gust_effect_value_used,
        coalesce(gf.has_sign_conflict, false)     as gust_has_sign_conflict,
        rn.is_flagged_class                       as rain_is_flagged_class,
        rn.is_above_measured_classes              as rain_is_above_measured_classes,
        gn.is_flagged_class                       as gust_is_flagged_class,
        gn.is_above_measured_classes              as gust_is_above_measured_classes
    from combination c
    left join department_effect rf
      on rf.department = c.department and rf.factor = 'rain' and rf.class = c.rain_class
    left join department_effect gf
      on gf.department = c.department and gf.factor = 'gust' and gf.class = c.gust_class
    join class_note rn
      on rn.department = c.department and rn.factor = 'rain' and rn.class = c.rain_class
    join class_note gn
      on gn.department = c.department and gn.factor = 'gust' and gn.class = c.gust_class
),

chosen as (
    select j.*,
           {{ weather_effect_larger_factor('rain_effect_pct', 'gust_effect_pct') }} as effect_factor
    from joined j
)

select
    department::text                                                     as department,
    rain_class::text                                                     as rain_class,
    gust_class::text                                                     as gust_class,
    (case effect_factor when 'rain' then rain_effect_pct
                        when 'gust' then gust_effect_pct end)::numeric   as selected_effect_pct,
    effect_factor::text                                                  as effect_factor,
    (case effect_factor when 'rain' then rain_effect_class
                        when 'gust' then gust_effect_class end)::text    as effect_class,
    (case effect_factor when 'rain' then rain_effect_value_used
                        when 'gust' then gust_effect_value_used end)::text as effect_value_used,
    (rain_has_sign_conflict or gust_has_sign_conflict)::boolean          as has_sign_conflict,
    (case
        when rain_effect_pct is not null and gust_effect_pct is not null
            then 'larger of rain and gust'
        when effect_factor is not null then 'smaller of full and out-of-sample'
        when rain_has_sign_conflict or gust_has_sign_conflict then 'sign conflict - not applied'
        when rain_is_above_measured_classes then rain_class || ' rain - no measured effect'
        when gust_is_above_measured_classes then gust_class || ' gusts - no measured effect'
        when rain_is_flagged_class or gust_is_flagged_class
            then 'no measured effect for this department'
        else 'no flagged class'
    end)::text                                                           as selection_reason
from chosen
