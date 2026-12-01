-- is_within_reload_window = hour_utc >= (newest fetched_at_utc of all history downloads
-- in Bronze − weather_overlap_days). Returns the hours where the flag differs.
with newest_fetch as (
    select max((record->>'fetched_at_utc')::timestamptz) as newest
    from {{ source('bronze', 'weather_history_raw') }}
)
select s.hour_utc, s.is_within_reload_window,
       s.hour_utc >= n.newest - interval '{{ var("weather_overlap_days") }} days' as expected
from {{ ref('weather_history_hour') }} s
cross join newest_fetch n
where s.is_within_reload_window is distinct from
      (s.hour_utc >= n.newest - interval '{{ var("weather_overlap_days") }} days')
