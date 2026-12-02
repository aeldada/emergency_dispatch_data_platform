-- silver.weather_history_hour has every UTC hour from silver_start_date 00:00 UTC up to
-- its last hour, which is the newest hour in Bronze (= the history watermark, the last
-- saved hour). Returns one row with the numbers when the first hour, the last hour or
-- the count is wrong; passes with 0 rows.
with silver as (
    select min(hour_utc) as first_hour, max(hour_utc) as last_hour, count(*) as rows_found
    from {{ ref('weather_history_hour') }}
),
bronze as (
    select max((record->>'hour_utc')::timestamptz) as newest_bronze_hour
    from {{ source('bronze', 'weather_history_raw') }}
)
select silver.*, bronze.newest_bronze_hour,
       (extract(epoch from bronze.newest_bronze_hour
                - ('{{ var("silver_start_date") }} 00:00:00+00')::timestamptz) / 3600 + 1)::bigint
           as rows_expected
from silver, bronze
where silver.first_hour <> ('{{ var("silver_start_date") }} 00:00:00+00')::timestamptz
   or silver.last_hour <> bronze.newest_bronze_hour
   or silver.rows_found <> (extract(epoch from bronze.newest_bronze_hour
                - ('{{ var("silver_start_date") }} 00:00:00+00')::timestamptz) / 3600 + 1)::bigint
