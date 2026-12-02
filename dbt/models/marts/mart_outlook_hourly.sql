-- Expected demand per hour for the next outlook_horizon_days local days (from tomorrow),
-- per service and area, plus a 'Citywide' total per service.
--
-- Method (hour-of-week average):
--   training years  = the latest outlook_training_years complete calendar years before
--                     today's San Francisco year (today = build date in the source time zone)
--   training hours  = dim_time hours whose local year is a training year; per service only
--                     from that service's first call onward (first hour with demand_calls > 0
--                     in mart_demand_hourly)
--   slot average    = sum of demand_calls in the slot / number of eligible training hours in
--                     the slot (slot = department x service x area x hour_of_week; hours without
--                     calls count as 0; a repeated fall-back hour counts as two hours)
--   expected_calls  = the slot average of the outlook hour's hour_of_week (decimal, not rounded)
--   Citywide        = sum of the 42 area rows for that hour and service
-- No seasons, no trend, no weather.

{% set tz = var('source_timezone') %}
{% set n_years = var('outlook_training_years') %}
{% set horizon = var('outlook_horizon_days') %}

with params as (
    select
        as_of_date,
        (extract(year from as_of_date)::integer - {{ n_years }})  as training_start_year,
        (extract(year from as_of_date)::integer - 1)               as training_end_year
    from (select (now() at time zone '{{ tz }}')::date as as_of_date) d
),

services as (
    -- each service with the first hour it has a demand call
    select s.department, s.source_value as service_source_value, s.service_name,
           f.first_call_hour_utc
    from {{ ref('dim_service') }} s
    join (
        select department, service_source_value, min(hour_utc) as first_call_hour_utc
        from {{ ref('mart_demand_hourly') }}
        where demand_calls > 0
        group by 1, 2
    ) f on f.department = s.department and f.service_source_value = s.source_value
),

training_hours as (
    select t.hour_utc, t.hour_of_week
    from {{ ref('dim_time') }} t
    cross join params p
    where t.year between p.training_start_year and p.training_end_year
),

eligible_hours as (
    -- number of training hours per service and hour-of-week slot
    select s.department, s.service_source_value, th.hour_of_week,
           count(*) as n_hours
    from services s
    join training_hours th on th.hour_utc >= s.first_call_hour_utc
    group by 1, 2, 3
),

training_calls as (
    select m.department, m.service_source_value, m.area, th.hour_of_week,
           sum(m.demand_calls) as calls
    from {{ ref('mart_demand_hourly') }} m
    join training_hours th on th.hour_utc = m.hour_utc
    join services s on s.department = m.department
                   and s.service_source_value = m.service_source_value
    where m.hour_utc >= s.first_call_hour_utc
    group by 1, 2, 3, 4
),

slot_average as (
    -- every service x area x slot, missing calls = 0
    select e.department, e.service_source_value, a.area, e.hour_of_week,
           coalesce(c.calls, 0)::numeric / e.n_hours as expected_calls
    from eligible_hours e
    cross join {{ ref('dim_area') }} a
    left join training_calls c on c.department = e.department
                              and c.service_source_value = e.service_source_value
                              and c.area = a.area
                              and c.hour_of_week = e.hour_of_week
),

outlook_hours as (
    select t.hour_utc, t.hour_local, t.date_local, t.hour_of_week
    from {{ ref('dim_time') }} t
    cross join params p
    where t.date_local between p.as_of_date + 1 and p.as_of_date + {{ horizon }}
),

area_rows as (
    select o.hour_utc, o.hour_local, o.date_local, o.hour_of_week,
           sa.department, sa.service_source_value, sa.area, sa.expected_calls
    from outlook_hours o
    join slot_average sa on sa.hour_of_week = o.hour_of_week
),

citywide_rows as (
    select hour_utc, hour_local, date_local, hour_of_week,
           department, service_source_value, 'Citywide'::text as area,
           sum(expected_calls) as expected_calls
    from area_rows
    group by 1, 2, 3, 4, 5, 6
),

all_rows as (
    select * from area_rows
    union all
    select * from citywide_rows
)

select
    r.hour_utc::timestamptz                  as hour_utc,
    r.hour_local::timestamp                  as hour_local,
    r.date_local::date                       as date_local,
    r.hour_of_week::integer                  as hour_of_week,
    r.department::text                       as department,
    r.service_source_value::text             as service_source_value,
    s.service_name::text                     as service_name,
    r.area::text                             as area,
    r.expected_calls::numeric                as expected_calls,
    p.training_start_year::integer           as training_start_year,
    p.training_end_year::integer             as training_end_year,
    p.as_of_date::date                       as as_of_date
from all_rows r
join services s on s.department = r.department
               and s.service_source_value = r.service_source_value
cross join params p
