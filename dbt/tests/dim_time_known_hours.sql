-- Fixed examples checked against the calendar. Passes with 0 rows.
--   2025-01-06 08:00 UTC = Monday 00:00 local (winter, UTC-8): hour_of_week 0
--   2025-07-06 06:00 UTC = Saturday 23:00 local (summer, UTC-7): hour_of_week 143
--   2025-11-02 08:00 and 09:00 UTC = both 01:00 local, flagged as repeated
--   2025-11-02 10:00 UTC = 02:00 local, not flagged
with expected (hour_utc, hour_local, weekday, hour_of_week, is_repeated) as (
    values
    ('2025-01-06 08:00+00'::timestamptz, '2025-01-06 00:00'::timestamp, 'Monday',   0,   false),
    ('2025-07-06 06:00+00'::timestamptz, '2025-07-05 23:00'::timestamp, 'Saturday', 143, false),
    ('2025-11-02 08:00+00'::timestamptz, '2025-11-02 01:00'::timestamp, 'Sunday',   145, true),
    ('2025-11-02 09:00+00'::timestamptz, '2025-11-02 01:00'::timestamp, 'Sunday',   145, true),
    ('2025-11-02 10:00+00'::timestamptz, '2025-11-02 02:00'::timestamp, 'Sunday',   146, false)
)
select e.*, t.hour_local as got_local, t.weekday as got_weekday,
       t.hour_of_week as got_hour_of_week, t.is_repeated_fallback_hour as got_repeated
from expected e
left join {{ ref('dim_time') }} t on t.hour_utc = e.hour_utc
where t.hour_utc is null
   or t.hour_local <> e.hour_local
   or t.weekday <> e.weekday
   or t.hour_of_week <> e.hour_of_week
   or t.is_repeated_fallback_hour <> e.is_repeated
