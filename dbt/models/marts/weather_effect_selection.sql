{#
  marts.weather_effect_selection: the weather effect applied to an hour, for every service
  and every combination of rain class and gust class. One row per service x rain class x
  gust class. Outlook and backtest join this table on service and classes, so the
  selection rules exist only here.

  Per factor (rain, gust):
    1. An effect matches the hour's class when it is the same class, or when the effect
       includes higher classes and the hour's class is at or above the effect's class.
    2. Only department and service effects of the row's service apply; call-type effects
       never apply.
    3. The most specific matching level wins (service before department).
    4. Of the effect's full-period and out-of-sample values, the one with the smaller
       absolute value is used, with its sign. When the two have opposite signs, the factor
       has no effect (sign conflict).
  When both factors have an effect, the one with the larger absolute value is applied.
  selection_reason says why the effect was chosen, or why none applies.
#}

with service as (
    select department, source_value as service_source_value, service_name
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
    select
        target_level, target_name, parent_service, factor,
        class as effect_class, class_sort_order, includes_higher_classes,
        effect_full_pct, effect_out_of_sample_pct
    from {{ ref('mart_weather_impact') }}
),

service_class as (
    -- every service with every class of each factor
    select s.department, s.service_source_value, s.service_name,
           c.factor, c.class, c.sort_order
    from service s
    cross join weather_class c
),

class_effect as (
    -- every effect whose class covers the class, at any level and for any target
    select sc.department, sc.service_source_value, sc.service_name, sc.factor, sc.class,
           e.target_level, e.target_name, e.parent_service, e.effect_class,
           e.effect_full_pct, e.effect_out_of_sample_pct
    from service_class sc
    join effect e
      on e.factor = sc.factor
     and (e.effect_class = sc.class
          or (e.includes_higher_classes and sc.sort_order >= e.class_sort_order))
),

service_effect as (
    -- effects of the row's own department or service, most specific level first
    select ce.*,
           row_number() over (
               partition by department, service_source_value, factor, class
               order by case target_level when 'service' then 1 else 2 end
           ) as level_rank,
           count(*) over (partition by department, service_source_value, factor, class)
               as n_levels
    from class_effect ce
    where (ce.target_level = 'department' and ce.target_name = ce.department)
       or (ce.target_level = 'service' and ce.target_name = ce.service_name)
),

factor_effect as (
    -- the effect of one factor for a service and class
    select
        department, service_source_value, factor, class,
        effect_class, target_level, target_name,
        effect_full_pct * effect_out_of_sample_pct < 0               as has_sign_conflict,
        case
            when effect_full_pct * effect_out_of_sample_pct < 0 then null
            when abs(effect_full_pct) <= abs(effect_out_of_sample_pct) then effect_full_pct
            else effect_out_of_sample_pct
        end                                                         as effect_pct,
        case
            when effect_full_pct * effect_out_of_sample_pct < 0 then null
            when abs(effect_full_pct) <= abs(effect_out_of_sample_pct) then 'full period'
            else 'out of sample'
        end                                                         as effect_value_used,
        n_levels > 1                                                as less_specific_level_dropped
    from service_effect
    where level_rank = 1
),

highest_measured_class as (
    select factor, max(class_sort_order) as sort_order
    from effect
    group by factor
),

class_note as (
    -- facts used for the reason when no effect applies
    select
        sc.department, sc.service_source_value, sc.factor, sc.class,
        coalesce(bool_or(ce.target_level in ('department', 'service')), false)
                                                                    as is_flagged_class,
        coalesce(bool_or(ce.target_level = 'call_type'
                         and ce.parent_service = sc.service_source_value), false)
                                                                    as has_call_type_effect,
        (count(ce.target_level) = 0 and sc.sort_order > h.sort_order) is true
                                                                    as is_above_measured_classes
    from service_class sc
    left join class_effect ce
      on ce.department = sc.department
     and ce.service_source_value = sc.service_source_value
     and ce.factor = sc.factor
     and ce.class = sc.class
    left join highest_measured_class h on h.factor = sc.factor
    group by sc.department, sc.service_source_value, sc.factor, sc.class, sc.sort_order, h.sort_order
),

combination as (
    select s.department, s.service_source_value, s.service_name,
           r.class as rain_class, g.class as gust_class
    from service s
    cross join (select class from weather_class where factor = 'rain') r
    cross join (select class from weather_class where factor = 'gust') g
),

joined as (
    select
        c.*,
        rf.effect_pct                     as rain_effect_pct,
        rf.effect_class                   as rain_effect_class,
        rf.target_level                   as rain_target_level,
        rf.target_name                    as rain_target_name,
        rf.effect_value_used              as rain_effect_value_used,
        rf.less_specific_level_dropped    as rain_less_specific_level_dropped,
        coalesce(rf.has_sign_conflict, false) as rain_has_sign_conflict,
        gf.effect_pct                     as gust_effect_pct,
        gf.effect_class                   as gust_effect_class,
        gf.target_level                   as gust_target_level,
        gf.target_name                    as gust_target_name,
        gf.effect_value_used              as gust_effect_value_used,
        gf.less_specific_level_dropped    as gust_less_specific_level_dropped,
        coalesce(gf.has_sign_conflict, false) as gust_has_sign_conflict,
        rn.is_flagged_class               as rain_is_flagged_class,
        rn.has_call_type_effect           as rain_has_call_type_effect,
        rn.is_above_measured_classes      as rain_is_above_measured_classes,
        gn.is_flagged_class               as gust_is_flagged_class,
        gn.has_call_type_effect           as gust_has_call_type_effect,
        gn.is_above_measured_classes      as gust_is_above_measured_classes
    from combination c
    left join factor_effect rf
      on rf.department = c.department and rf.service_source_value = c.service_source_value
     and rf.factor = 'rain' and rf.class = c.rain_class
    left join factor_effect gf
      on gf.department = c.department and gf.service_source_value = c.service_source_value
     and gf.factor = 'gust' and gf.class = c.gust_class
    join class_note rn
      on rn.department = c.department and rn.service_source_value = c.service_source_value
     and rn.factor = 'rain' and rn.class = c.rain_class
    join class_note gn
      on gn.department = c.department and gn.service_source_value = c.service_source_value
     and gn.factor = 'gust' and gn.class = c.gust_class
),

chosen as (
    select
        j.*,
        case
            when rain_effect_pct is not null
                 and (gust_effect_pct is null or abs(rain_effect_pct) >= abs(gust_effect_pct))
                then 'rain'
            when gust_effect_pct is not null then 'gust'
        end as effect_factor
    from joined j
)

select
    department::text                                                     as department,
    service_source_value::text                                           as service_source_value,
    service_name::text                                                   as service_name,
    rain_class::text                                                     as rain_class,
    gust_class::text                                                     as gust_class,
    (case effect_factor when 'rain' then rain_effect_pct
                        when 'gust' then gust_effect_pct end)::numeric   as selected_effect_pct,
    effect_factor::text                                                  as effect_factor,
    (case effect_factor when 'rain' then rain_effect_class
                        when 'gust' then gust_effect_class end)::text    as effect_class,
    (case effect_factor when 'rain' then rain_target_level
                        when 'gust' then gust_target_level end)::text    as effect_source_level,
    (case effect_factor when 'rain' then rain_target_name
                        when 'gust' then gust_target_name end)::text     as effect_source_name,
    (case effect_factor when 'rain' then rain_effect_value_used
                        when 'gust' then gust_effect_value_used end)::text as effect_value_used,
    (rain_has_sign_conflict or gust_has_sign_conflict)::boolean          as has_sign_conflict,
    (case
        when rain_effect_pct is not null and gust_effect_pct is not null
            then 'larger of rain and gust'
        when effect_factor = 'rain' and rain_less_specific_level_dropped then 'most specific level'
        when effect_factor = 'gust' and gust_less_specific_level_dropped then 'most specific level'
        when effect_factor is not null then 'smaller of full and out-of-sample'
        when rain_has_sign_conflict or gust_has_sign_conflict then 'sign conflict - not applied'
        when rain_is_above_measured_classes then rain_class || ' rain - no measured effect'
        when gust_is_above_measured_classes then gust_class || ' gusts - no measured effect'
        when rain_has_call_type_effect or gust_has_call_type_effect
            then 'call-type effect not applied'
        when rain_is_flagged_class or gust_is_flagged_class
            then 'no measured effect for this service'
        else 'no flagged class'
    end)::text                                                           as selection_reason
from chosen
