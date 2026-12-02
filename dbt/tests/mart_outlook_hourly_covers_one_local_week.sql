-- The outlook covers the 7 local days after today: 168 distinct hours, or 167/169
-- when a clock change falls in that week. The expected count is the real elapsed
-- time from local midnight of today + 1 to local midnight of today + 8.
-- Returns a row when it differs; passes with 0 rows.
with today as (
    select (now() at time zone '{{ var("source_timezone") }}')::date as d
),
expected as (
    select (extract(epoch from
              ((d + 1 + {{ var('outlook_horizon_days') }})::timestamp at time zone '{{ var("source_timezone") }}')
            - ((d + 1)::timestamp at time zone '{{ var("source_timezone") }}')) / 3600)::bigint as hours
    from today
),
actual as (
    select count(distinct hour_utc) as hours,
           min(date_local) as first_day, max(date_local) as last_day
    from {{ ref('mart_outlook_hourly') }}
)
select a.hours as hours_found, e.hours as hours_expected, a.first_day, a.last_day
from actual a cross join expected e cross join today
where a.hours <> e.hours
   or a.hours not in (167, 168, 169)
   or a.first_day <> today.d + 1
   or a.last_day <> today.d + {{ var('outlook_horizon_days') }}
