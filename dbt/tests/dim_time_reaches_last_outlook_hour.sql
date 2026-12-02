-- dim_time ends at or after 23:00 local on today + outlook_horizon_days (the last
-- outlook hour), today = the San Francisco date now, and at or after the latest call
-- hour. Passes with 0 rows.
with bounds as (
    select max(hour_utc) as last_hour,
           max(hour_utc) filter (where not is_future) as last_call_hour
    from {{ ref('dim_time') }}
),
target as (
    select (((now() at time zone '{{ var("source_timezone") }}')::date
             + {{ var('outlook_horizon_days') }})::timestamp + interval '23 hours')
           at time zone '{{ var("source_timezone") }}' as last_outlook_hour
)
select b.last_hour, b.last_call_hour, t.last_outlook_hour
from bounds b cross join target t
where b.last_hour < t.last_outlook_hour
   or b.last_hour < b.last_call_hour
   or b.last_call_hour is null
