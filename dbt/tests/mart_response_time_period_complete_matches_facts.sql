-- is_period_complete recomputed from the facts: true when the latest received local
-- date of the department (police: every call kind) is on or after the start of the
-- next period
{% set tz = var('source_timezone') %}
with latest as (
    select 'Fire/EMS'::text as department, max(received_utc) as latest_utc
    from {{ ref('fct_fire_call') }}
    union all
    select 'Police'::text, max(received_utc)
    from {{ ref('fct_police_call') }}
)
select m.department, m.level, m.period_type, m.period_start, m.area, m.service, m.priority
from {{ ref('mart_response_time') }} m
left join latest l on l.department = m.department
where m.is_period_complete is distinct from coalesce(
        (l.latest_utc at time zone '{{ tz }}')::date
          >= case m.period_type when 'month' then (m.period_start + interval '1 month')::date
                                when 'year'  then (m.period_start + interval '1 year')::date end,
        false)
