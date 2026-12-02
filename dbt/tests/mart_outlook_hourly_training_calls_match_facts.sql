-- Recomputes every slot average from the Gold facts and dim_time, independently of
-- mart_demand_hourly: demand calls (fire/EMS: all calls; police: is_demand_call) per
-- service x area x hour_of_week in the training years, divided by the training hours
-- in the slot from the service's first demand call onward. The mart value times the
-- number of hours must give back the fact count (tolerance for the decimal division).
-- Only slots that occur in the outlook week are compared. Passes with 0 rows.
with params as (
    select extract(year from (now() at time zone '{{ var("source_timezone") }}')::date)::integer as y
),
calls as (
    select department, service_source_value, area, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, service_source_value, area, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
first_call as (
    select department, service_source_value, min(hour_utc) as first_hour
    from calls group by 1, 2
),
training as (
    select t.hour_utc, t.hour_of_week
    from {{ ref('dim_time') }} t cross join params p
    where t.year between p.y - {{ var('outlook_training_years') }} and p.y - 1
),
hours as (
    select f.department, f.service_source_value, tr.hour_of_week, count(*) as n_hours
    from first_call f join training tr on tr.hour_utc >= f.first_hour
    group by 1, 2, 3
),
fact_calls as (
    select c.department, c.service_source_value, c.area, tr.hour_of_week, count(*) as calls
    from calls c join training tr on tr.hour_utc = c.hour_utc
    group by 1, 2, 3, 4
),
mart_slots as (
    select distinct department, service_source_value, area, hour_of_week, expected_calls
    from {{ ref('mart_outlook_hourly') }}
    where area <> 'Citywide'
)
select m.*, h.n_hours, coalesce(f.calls, 0) as fact_calls,
       m.expected_calls * h.n_hours as mart_calls
from mart_slots m
left join hours h using (department, service_source_value, hour_of_week)
left join fact_calls f using (department, service_source_value, area, hour_of_week)
where h.n_hours is null
   or abs(m.expected_calls * h.n_hours - coalesce(f.calls, 0)) > 0.000001
union all
-- a slot must have exactly one value
select department, service_source_value, area, hour_of_week, null, null, count(*), null
from mart_slots
group by 1, 2, 3, 4
having count(*) > 1
