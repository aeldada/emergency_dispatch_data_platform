-- Training years are the latest outlook_training_years complete calendar years before
-- today's San Francisco year, and as_of_date is today's San Francisco date, on every row.
-- Passes with 0 rows.
with today as (
    select (now() at time zone '{{ var("source_timezone") }}')::date as d
)
select distinct m.as_of_date, m.training_start_year, m.training_end_year
from {{ ref('mart_outlook_hourly') }} m cross join today
where m.as_of_date <> today.d
   or m.training_end_year <> extract(year from today.d)::integer - 1
   or m.training_start_year <> extract(year from today.d)::integer - {{ var('outlook_training_years') }}
