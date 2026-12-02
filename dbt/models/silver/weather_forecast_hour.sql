{#
  silver.weather_forecast_hour — one row per forecast download and target hour
  (key: fetched_at_utc + hour_utc). Every download is kept: forecasts for the same
  hour from different days are different versions, not duplicates.

  If the same download reached Bronze twice, the Bronze row loaded last is kept.
#}

{%- set tz = var('source_timezone') -%}

with bronze as (

    select
        (record->>'hour_utc')::timestamptz          as hour_utc,
        (record->>'fetched_at_utc')::timestamptz    as fetched_at_utc,
        record, source_file, file_row, loaded_at
    from {{ source('bronze', 'weather_forecast_raw') }}

),

one_copy as (

    select *
    from (
        select
            bronze.*,
            row_number() over (
                partition by fetched_at_utc, hour_utc
                order by loaded_at desc, file_row desc
            ) as copy_rank
        from bronze
    ) ranked
    where copy_rank = 1

)

select
    fetched_at_utc,
    hour_utc,
    (hour_utc at time zone '{{ tz }}')                       as hour_local,

    -- forecast values (Open-Meteo units)
    (record->>'precipitation')::numeric                      as precipitation_mm,
    (record->>'wind_gusts_10m')::numeric                     as wind_gusts_10m_kmh,
    (record->>'temperature_2m')::numeric                     as temperature_2m_c,
    (record->>'wind_speed_10m')::numeric                     as wind_speed_10m_kmh,

    -- grid point the API answered for (differs from the history grid point)
    (record->>'grid_latitude')::numeric                      as grid_latitude,
    (record->>'grid_longitude')::numeric                     as grid_longitude,
    (record->>'grid_elevation')::numeric                     as grid_elevation_m,

    record->>'run_id'                                        as run_id,

    -- Bronze position, for tracing a row back to its S3 file
    source_file,
    file_row,
    loaded_at                                                as bronze_loaded_at

from one_copy
