-- fct_weather_hour has every hour, without gaps, from dim_time's first hour up to the
-- latest Silver history hour minus one (the last hour whose h+1 precipitation exists),
-- and the repeated-hour flag equals dim_time's. Returns a row when a rule is broken.
with expected as (
    select (select min(hour_utc) from {{ ref('dim_time') }})                              as first_hour,
           (select max(hour_utc) from {{ ref('weather_history_hour') }}) - interval '1 hour' as last_hour
),
actual as (
    select min(hour_utc) as first_hour, max(hour_utc) as last_hour, count(*) as rows_found
    from {{ ref('fct_weather_hour') }}
)
select 'range or count' as problem, a.first_hour, a.last_hour, a.rows_found,
       (extract(epoch from e.last_hour - e.first_hour) / 3600 + 1)::bigint as rows_expected
from actual a, expected e
where a.first_hour <> e.first_hour
   or a.last_hour <> e.last_hour
   or a.rows_found <> (extract(epoch from e.last_hour - e.first_hour) / 3600 + 1)::bigint
union all
select 'repeated-hour flag differs from dim_time', f.hour_utc, null, null, null
from {{ ref('fct_weather_hour') }} f
join {{ ref('dim_time') }} d using (hour_utc)
where f.is_repeated_fallback_hour <> d.is_repeated_fallback_hour
