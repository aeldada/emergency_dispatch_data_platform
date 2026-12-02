-- Hourly demand per service and area, 2015 onwards. One row per UTC hour × department ×
-- service × area that has at least one call of any kind (sparse: no zero rows).
-- demand_calls: fire/EMS = all calls; police = 911 calls plus 311/HSOC calls.
-- calls_911, calls_hsoc, calls_officer_initiated: police only; NULL on fire/EMS rows
-- (not applicable). A police row can have demand_calls = 0 when it only has
-- officer-initiated calls: sum the counts or filter demand_calls > 0, never count rows.

with fire as (
    select hour_utc, department, service_source_value, area,
           count(*)::integer      as demand_calls,
           null::integer          as calls_911,
           null::integer          as calls_hsoc,
           null::integer          as calls_officer_initiated
    from {{ ref('fct_fire_call') }}
    group by 1, 2, 3, 4
),
police as (
    select hour_utc, department, service_source_value, area,
           count(*) filter (where is_demand_call)::integer        as demand_calls,
           count(*) filter (where is_911_call)::integer           as calls_911,
           count(*) filter (where onview_flag = 'HSOC')::integer  as calls_hsoc,
           count(*) filter (where onview_flag = 'Y')::integer     as calls_officer_initiated
    from {{ ref('fct_police_call') }}
    group by 1, 2, 3, 4
),
calls as (
    select * from fire
    union all
    select * from police
)
select
    c.hour_utc::timestamptz                    as hour_utc,
    t.hour_local::timestamp                    as hour_local,
    t.date_local::date                         as date_local,
    t.weekday::text                            as weekday,
    t.weekday_number::integer                  as weekday_number,
    t.hour_of_day::integer                     as hour_of_day,
    t.hour_of_week::integer                    as hour_of_week,
    t.month::integer                           as month,
    t.year::integer                            as year,
    t.is_repeated_fallback_hour::boolean       as is_repeated_fallback_hour,
    c.department::text                         as department,
    c.service_source_value::text               as service_source_value,
    s.service_name::text                       as service_name,
    c.area::text                               as area,
    c.demand_calls,
    c.calls_911,
    c.calls_hsoc,
    c.calls_officer_initiated
from calls c
join {{ ref('dim_time') }}    t on t.hour_utc = c.hour_utc
join {{ ref('dim_service') }} s on s.department = c.department
                               and s.source_value = c.service_source_value
