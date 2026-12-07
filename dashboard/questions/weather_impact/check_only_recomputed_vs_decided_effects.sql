-- Check only: the decided effects next to the same effects recomputed on pipeline data.
select
    target_level                        as level,
    target_name                         as name,
    factor                              as weather,
    class,
    seed_effect_full_pct                as decided_full_pct,
    recomputed_effect_full_pct          as recomputed_full_pct,
    seed_effect_out_of_sample_pct       as decided_out_of_sample_pct,
    recomputed_effect_out_of_sample_pct as recomputed_out_of_sample_pct,
    recomputed_outcome,
    class_hours_warning
from marts.weather_effect_comparison
order by factor, class, target_level, target_name
