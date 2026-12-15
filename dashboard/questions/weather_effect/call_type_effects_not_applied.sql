-- Weather effects measured for single call types. The outlook does not apply them.
select
    target_name                 as call_type,
    parent_service,
    factor                      as weather,
    class,
    measured_range_label        as measured_range,
    effect_full_pct             as effect_2024_2025_pct,
    effect_out_of_sample_pct    as effect_out_of_sample_pct
from marts.mart_weather_impact
where target_level = 'call_type'
order by factor, class_sort_order, target_name
