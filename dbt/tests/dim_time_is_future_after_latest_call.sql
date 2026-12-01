-- is_future is false up to and including the hour of the latest received call in
-- Silver (fire/EMS or police) and true after it. Passes with 0 rows.
with latest as (
    select date_trunc('hour', max(received_utc) at time zone 'UTC') at time zone 'UTC' as hour_utc
    from (
        select received_utc from {{ ref('fire_ems_call') }}
        union all
        select received_utc from {{ ref('police_call') }}
    ) c
)
select t.hour_utc, t.is_future, l.hour_utc as latest_call_hour
from {{ ref('dim_time') }} t cross join latest l
where t.is_future is distinct from (t.hour_utc > l.hour_utc)
