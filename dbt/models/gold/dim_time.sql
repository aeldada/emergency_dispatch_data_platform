-- One row per UTC hour, with no gaps, from the start of the Silver period to the
-- hour of the latest received call in Silver (fire/EMS or police). Hours with no
-- calls are included: the baseline and zero-fill need them.
-- Local values use the source time zone (America/Los_Angeles).

with bounds as (

    select
        -- Silver starts at local midnight of silver_start_date; converted to UTC
        ('{{ var("silver_start_date") }}'::timestamp at time zone '{{ var("source_timezone") }}') as start_utc,
        (select max(received_utc) from (
            select received_utc from {{ ref('fire_ems_call') }}
            union all
            select received_utc from {{ ref('police_call') }}
        ) c) as end_utc

),

hours as (

    -- generate_series on timestamptz steps in absolute hours, so the clock
    -- changes give 23- and 25-hour local days automatically
    select generate_series(
        date_trunc('hour', start_utc at time zone 'UTC') at time zone 'UTC',
        date_trunc('hour', end_utc   at time zone 'UTC') at time zone 'UTC',
        interval '1 hour'
    ) as hour_utc
    from bounds

),

local as (

    select
        hour_utc,
        hour_utc at time zone '{{ var("source_timezone") }}' as hour_local
    from hours

)

select
    hour_utc::timestamptz                                       as hour_utc,
    hour_local::timestamp                                       as hour_local,
    hour_local::date                                            as date_local,
    trim(to_char(hour_local, 'Day'))::text                      as weekday,         -- Monday … Sunday
    extract(isodow from hour_local)::integer                    as weekday_number,  -- 1 = Monday … 7 = Sunday
    extract(hour from hour_local)::integer                      as hour_of_day,     -- 0 … 23 (local)
    ((extract(isodow from hour_local)::integer - 1) * 24
      + extract(hour from hour_local)::integer)::integer        as hour_of_week,    -- 0 = Monday 00:00 … 167 = Sunday 23:00
    extract(week from hour_local)::integer                      as iso_week,
    extract(isoyear from hour_local)::integer                   as iso_year,        -- year the ISO week belongs to
    extract(month from hour_local)::integer                     as month,
    extract(year from hour_local)::integer                      as year,
    -- true for both UTC hours that share one local hour on the November
    -- clock-change day (local 01:00 appears twice). Marks only; correcting these calls is still open.
    (count(*) over (partition by hour_local) > 1)::boolean      as is_repeated_fallback_hour
from local
