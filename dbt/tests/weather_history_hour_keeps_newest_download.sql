-- For every hour, Silver holds the newest Bronze download: no Bronze copy of the same
-- hour is later by (fetched_at_utc, Bronze load time, row in file), and Silver's values
-- equal those of the Bronze row it names. Returns the hours that break either rule.
with silver as (
    select * from {{ ref('weather_history_hour') }}
),
bronze as (
    select (record->>'hour_utc')::timestamptz as hour_utc,
           (record->>'fetched_at_utc')::timestamptz as fetched_at_utc,
           record, source_file, file_row, loaded_at
    from {{ source('bronze', 'weather_history_raw') }}
),
later_copy as (
    select s.hour_utc, 'a later Bronze download exists' as problem
    from silver s
    join bronze b
      on b.hour_utc = s.hour_utc
     and (b.fetched_at_utc, b.loaded_at, b.file_row) > (s.fetched_at_utc, s.bronze_loaded_at, s.file_row)
    group by s.hour_utc
),
value_mismatch as (
    select s.hour_utc, 'values differ from the named Bronze row' as problem
    from silver s
    join bronze b on b.source_file = s.source_file and b.file_row = s.file_row
    where b.hour_utc <> s.hour_utc
       or (b.record->>'precipitation')::numeric  is distinct from s.precipitation_mm
       or (b.record->>'wind_gusts_10m')::numeric is distinct from s.wind_gusts_10m_kmh
       or (b.record->>'temperature_2m')::numeric is distinct from s.temperature_2m_c
       or (b.record->>'wind_speed_10m')::numeric is distinct from s.wind_speed_10m_kmh
)
select * from later_copy
union all
select * from value_mismatch
