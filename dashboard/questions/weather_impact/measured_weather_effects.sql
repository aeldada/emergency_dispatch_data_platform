-- The decided weather effects, each with the level it applies to.
select
    target_level                as applies_to_level,
    target_name                 as name,
    parent_service,
    factor                      as weather,
    class,
    measured_range_label        as measured_range,
    effect_full_pct             as effect_2024_2025_pct,
    effect_out_of_sample_pct    as effect_out_of_sample_pct,
    class_hours_2024_2025       as class_hours_2024_2025
from marts.mart_weather_impact
order by factor, class_sort_order, target_level, target_name
