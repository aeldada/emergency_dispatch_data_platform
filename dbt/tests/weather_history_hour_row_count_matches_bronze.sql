-- silver.weather_history_hour has exactly one row per distinct Bronze hour on or after
-- silver_start_date 00:00 UTC. Returns one row with both counts if they differ.
with expected as (
    select count(distinct (record->>'hour_utc')::timestamptz) as n
    from {{ source('bronze', 'weather_history_raw') }}
    where (record->>'hour_utc')::timestamptz >= ('{{ var("silver_start_date") }} 00:00:00+00')::timestamptz
),
actual as (
    select count(*) as n from {{ ref('weather_history_hour') }}
)
select expected.n as expected_rows, actual.n as actual_rows
from expected, actual
where expected.n <> actual.n
