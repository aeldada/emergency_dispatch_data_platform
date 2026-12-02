-- marts.mart_weather_impact holds exactly the rows of the seed weather_impact with
-- unchanged values (G4: no recomputation). Returns seed rows missing or changed in the
-- mart, and mart rows not in the seed.
with seed as (
    select target_level, target_name, parent_service, factor, class, includes_higher_classes,
           effect_full_pct, effect_out_of_sample_pct, class_hours_2024_2025, source_test
    from {{ ref('weather_impact') }}
),
mart as (
    select target_level, target_name, parent_service, factor, class, includes_higher_classes,
           effect_full_pct, effect_out_of_sample_pct, class_hours_2024_2025, source_test
    from {{ ref('mart_weather_impact') }}
)
(select 'in seed, not in mart' as problem, * from seed except select 'in seed, not in mart', * from mart)
union all
(select 'in mart, not in seed', * from mart except select 'in mart, not in seed', * from seed)
