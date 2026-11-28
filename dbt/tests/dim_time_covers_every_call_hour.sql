-- Every received hour of every Silver call exists in dim_time, so no fact row
-- can lose its time. Returns missing hours with their source; passes with 0 rows.
with call_hours as (
    select 'fire_ems_call' as source_table,
           date_trunc('hour', received_utc at time zone 'UTC') at time zone 'UTC' as hour_utc
    from {{ ref('fire_ems_call') }}
    union
    select 'police_call',
           date_trunc('hour', received_utc at time zone 'UTC') at time zone 'UTC'
    from {{ ref('police_call') }}
)
select c.source_table, c.hour_utc
from call_hours c
where not exists (select 1 from {{ ref('dim_time') }} t where t.hour_utc = c.hour_utc)
