-- hour_local in silver.weather_history_hour is the UTC hour converted with the
-- America/Los_Angeles rules, checked on fixed dates (expected values written out,
-- no offset used in the model):
--   winter and summer noon; 2025-03-09 spring forward (local 02:00 does not exist);
--   2025-11-02 fall back (local 01:00 occurs twice).
-- Returns the cases that are missing from Silver or do not match.
with cases(hour_utc, expected_local) as (
    values
        ('2025-01-15 20:00:00+00'::timestamptz, '2025-01-15 12:00:00'::timestamp),
        ('2025-07-01 19:00:00+00'::timestamptz, '2025-07-01 12:00:00'::timestamp),
        ('2025-03-09 09:00:00+00'::timestamptz, '2025-03-09 01:00:00'::timestamp),
        ('2025-03-09 10:00:00+00'::timestamptz, '2025-03-09 03:00:00'::timestamp),
        ('2025-11-02 08:00:00+00'::timestamptz, '2025-11-02 01:00:00'::timestamp),
        ('2025-11-02 09:00:00+00'::timestamptz, '2025-11-02 01:00:00'::timestamp),
        ('2025-11-02 10:00:00+00'::timestamptz, '2025-11-02 02:00:00'::timestamp)
)
select c.hour_utc, c.expected_local, s.hour_local as actual_local
from cases c
left join {{ ref('weather_history_hour') }} s on s.hour_utc = c.hour_utc
where s.hour_local is distinct from c.expected_local
