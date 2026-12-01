{#
  silver.weather_history_revisions — one row per history download (key: source_file;
  one download = one API call = one Bronze file).

  Each hour in a download is compared with the PREVIOUS download of the same hour
  (ordered like Silver: fetched_at_utc, then Bronze load time, then row in file):
    new hour   = no earlier download had this hour
    re-read    = an earlier download had it; then changed (any of the four values
                 differs) or unchanged. Precipitation and gusts are also counted alone.
  Values are compared exactly as delivered (numeric, null-safe).
#}

with bronze as (

    select
        source_file,
        record->>'run_id'                                   as run_id,
        (record->>'hour_utc')::timestamptz                  as hour_utc,
        (record->>'fetched_at_utc')::timestamptz            as fetched_at_utc,
        (record->>'precipitation')::numeric                 as precipitation_mm,
        (record->>'wind_gusts_10m')::numeric                as wind_gusts_10m_kmh,
        (record->>'temperature_2m')::numeric                as temperature_2m_c,
        (record->>'wind_speed_10m')::numeric                as wind_speed_10m_kmh,
        file_row, loaded_at
    from {{ source('bronze', 'weather_history_raw') }}

),

with_previous as (

    select
        bronze.*,
        lag(source_file)        over w as previous_source_file,
        lag(precipitation_mm)   over w as previous_precipitation_mm,
        lag(wind_gusts_10m_kmh) over w as previous_wind_gusts_10m_kmh,
        lag(temperature_2m_c)   over w as previous_temperature_2m_c,
        lag(wind_speed_10m_kmh) over w as previous_wind_speed_10m_kmh
    from bronze
    window w as (partition by hour_utc order by fetched_at_utc, loaded_at, file_row)

),

compared as (

    select
        *,
        previous_source_file is null                                             as is_new_hour,
        precipitation_mm   is distinct from previous_precipitation_mm            as precipitation_changed,
        wind_gusts_10m_kmh is distinct from previous_wind_gusts_10m_kmh          as gusts_changed,
        temperature_2m_c   is distinct from previous_temperature_2m_c            as temperature_changed,
        wind_speed_10m_kmh is distinct from previous_wind_speed_10m_kmh          as wind_speed_changed
    from with_previous

)

select
    source_file,
    min(run_id)                                                         as run_id,
    min(fetched_at_utc)                                                 as fetched_at_utc,
    min(hour_utc)                                                       as first_hour_utc,
    max(hour_utc)                                                       as last_hour_utc,
    count(*)                                                            as hours_in_download,
    count(*) filter (where is_new_hour)                                 as hours_new,
    count(*) filter (where not is_new_hour)                             as hours_reread,
    count(*) filter (where not is_new_hour and precipitation_changed)   as hours_precipitation_changed,
    count(*) filter (where not is_new_hour and gusts_changed)           as hours_gusts_changed,
    count(*) filter (where not is_new_hour and temperature_changed)     as hours_temperature_changed,
    count(*) filter (where not is_new_hour and wind_speed_changed)      as hours_wind_speed_changed,
    count(*) filter (where not is_new_hour and (precipitation_changed or gusts_changed
                                                or temperature_changed or wind_speed_changed))
                                                                        as hours_any_changed,
    count(*) filter (where not is_new_hour and not (precipitation_changed or gusts_changed
                                                    or temperature_changed or wind_speed_changed))
                                                                        as hours_unchanged
from compared
group by source_file
