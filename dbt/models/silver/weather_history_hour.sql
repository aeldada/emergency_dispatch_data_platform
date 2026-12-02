{#
  silver.weather_history_hour — one row per UTC hour (key: hour_utc), from 2015-01-01 00:00 UTC.

  Steps, in order:
    1. read every history download from Bronze (backfill years + daily re-reads)
    2. keep the newest download of each hour: latest fetched_at_utc, then the Bronze
       row loaded last, then the highest row in file (same order as D-54)
    3. keep hours from silver_start_date (00:00 UTC; the source is hourly UTC data)
    4. cast types; add the San Francisco local hour (var source_timezone)
    5. is_within_reload_window: the hour can still be re-read and revised by a later
       daily run (hour_utc >= newest fetch of any history download − weather_overlap_days)
#}

{%- set tz = var('source_timezone') -%}

with bronze as (

    select
        (record->>'hour_utc')::timestamptz          as hour_utc,
        (record->>'fetched_at_utc')::timestamptz    as fetched_at_utc,
        record, source_file, file_row, loaded_at
    from {{ source('bronze', 'weather_history_raw') }}

),

newest_download as (

    select *
    from (
        select
            bronze.*,
            row_number() over (
                partition by hour_utc
                order by fetched_at_utc desc, loaded_at desc, file_row desc
            ) as download_rank
        from bronze
    ) ranked
    where download_rank = 1

),

reload_window as (

    select max(fetched_at_utc) - make_interval(days => {{ var('weather_overlap_days') }})
               as reload_window_start_utc
    from bronze

)

select
    n.hour_utc,
    (n.hour_utc at time zone '{{ tz }}')                     as hour_local,

    -- weather values (Open-Meteo units)
    (n.record->>'precipitation')::numeric                    as precipitation_mm,
    (n.record->>'wind_gusts_10m')::numeric                   as wind_gusts_10m_kmh,
    (n.record->>'temperature_2m')::numeric                   as temperature_2m_c,
    (n.record->>'wind_speed_10m')::numeric                   as wind_speed_10m_kmh,

    -- grid point the API answered for (differs from the requested point)
    (n.record->>'grid_latitude')::numeric                    as grid_latitude,
    (n.record->>'grid_longitude')::numeric                   as grid_longitude,
    (n.record->>'grid_elevation')::numeric                   as grid_elevation_m,

    -- download that won
    n.fetched_at_utc,
    n.record->>'run_id'                                      as run_id,
    n.hour_utc >= w.reload_window_start_utc                  as is_within_reload_window,

    -- Bronze position, for tracing a row back to its S3 file
    n.source_file,
    n.file_row,
    n.loaded_at                                              as bronze_loaded_at

from newest_download n
cross join reload_window w
where n.hour_utc >= ('{{ var("silver_start_date") }} 00:00:00+00')::timestamptz
