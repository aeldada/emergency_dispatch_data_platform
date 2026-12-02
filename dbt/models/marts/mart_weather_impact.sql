{#
  marts.mart_weather_impact — the decided weather effects (D-19), one row per row of the seed
  weather_impact (target × weather class), with the class bounds that were measured and
  the class sort order from the class dims. Values come from the seed only: nothing is
  recomputed here (owner decisions G1, G2, G4). Recomputed effects are in the separate
  report weather_effect_comparison.

  measured_*: the range the test measured. For rows with includes_higher_classes (P21
  advisory, owner decision D1) the upper bound is dropped: ">= 72.4 km/h (incl. warning)".
#}

with weather_class as (
    select 'rain' as factor, rain_class as class, lower_mm as lower_bound, upper_mm as upper_bound,
           lower_is_inclusive, upper_is_inclusive, sort_order, 'mm/h' as unit
    from {{ ref('dim_rain_class') }}
    union all
    select 'gust', gust_class, lower_kmh, upper_kmh,
           lower_is_inclusive, upper_is_inclusive, sort_order, 'km/h'
    from {{ ref('dim_gust_class') }}
),

higher_classes as (
    -- names of all classes above each class, for the "(incl. …)" label
    select c.factor, c.class, string_agg(h.class, ', ' order by h.sort_order) as names
    from weather_class c
    join weather_class h on h.factor = c.factor and h.sort_order > c.sort_order
    group by c.factor, c.class
),

measured as (
    select
        i.*,
        c.sort_order,
        c.unit,
        c.lower_bound                                                        as measured_lower,
        case when i.includes_higher_classes then null else c.upper_bound end as measured_upper,
        c.lower_is_inclusive                                                 as measured_lower_is_inclusive,
        case when i.includes_higher_classes then null else c.upper_is_inclusive end
                                                                             as measured_upper_is_inclusive,
        h.names                                                              as higher_class_names
    from {{ ref('weather_impact') }} i
    join weather_class c on c.factor = i.factor and c.class = i.class
    left join higher_classes h on h.factor = i.factor and h.class = i.class
)

select
    target_level::text                                   as target_level,
    target_name::text                                    as target_name,
    parent_service::text                                 as parent_service,
    factor::text                                         as factor,
    class::text                                          as class,
    sort_order::integer                                  as class_sort_order,
    includes_higher_classes::boolean                     as includes_higher_classes,
    measured_lower::numeric                              as measured_lower,
    measured_upper::numeric                              as measured_upper,
    measured_lower_is_inclusive::boolean                 as measured_lower_is_inclusive,
    measured_upper_is_inclusive::boolean                 as measured_upper_is_inclusive,
    unit::text                                           as unit,
    (case when measured_lower_is_inclusive then '>= ' else '> ' end || measured_lower
     || case when measured_upper is null then ''
             else case when measured_upper_is_inclusive then ' and <= ' else ' and < ' end
                  || measured_upper end
     || ' ' || unit
     || case when includes_higher_classes then ' (incl. ' || higher_class_names || ')' else '' end
    )::text                                              as measured_range_label,
    effect_full_pct::numeric                             as effect_full_pct,
    effect_out_of_sample_pct::numeric                    as effect_out_of_sample_pct,
    class_hours_2024_2025::integer                       as class_hours_2024_2025,
    source_test::text                                    as source_test
from measured
