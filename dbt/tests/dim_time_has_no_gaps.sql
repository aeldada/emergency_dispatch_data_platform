-- dim_time has exactly one row per hour between its first and last hour.
-- Returns a row when the count differs; passes with 0 rows.
select min(hour_utc) as first_hour, max(hour_utc) as last_hour, count(*) as rows_found,
       (extract(epoch from max(hour_utc) - min(hour_utc)) / 3600 + 1)::bigint as rows_expected
from {{ ref('dim_time') }}
having count(*) <> (extract(epoch from max(hour_utc) - min(hour_utc)) / 3600 + 1)::bigint
