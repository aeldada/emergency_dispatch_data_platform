-- silver.weather_history_revisions adds up:
--   per download: hours_in_download = hours_new + hours_reread,
--                 hours_reread = hours_any_changed + hours_unchanged,
--                 each single-variable count <= hours_any_changed;
--   in total: one row per Bronze history file, all Bronze rows counted, and the new
--             hours together = distinct Bronze hours.
-- Returns the broken rule.
with r as (
    select * from {{ ref('weather_history_revisions') }}
),
bronze as (
    select count(*) as rows_total,
           count(distinct source_file) as files,
           count(distinct record->>'hour_utc') as hours
    from {{ source('bronze', 'weather_history_raw') }}
)
select source_file as item, 'per-download counts do not add up' as problem
from r
where hours_in_download <> hours_new + hours_reread
   or hours_reread <> hours_any_changed + hours_unchanged
   or greatest(hours_precipitation_changed, hours_gusts_changed,
               hours_temperature_changed, hours_wind_speed_changed) > hours_any_changed
union all
select 'all downloads', 'totals differ from Bronze'
from bronze
where (select count(*) from r) <> bronze.files
   or (select sum(hours_in_download) from r) <> bronze.rows_total
   or (select sum(hours_new) from r) <> bronze.hours
