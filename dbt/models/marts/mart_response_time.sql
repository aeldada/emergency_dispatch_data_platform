-- Response times per period, area and service (fire/EMS) or priority (police), 2015 onwards.
-- Two metrics: call-to-arrival (c2a: received -> on scene) and dispatch-to-arrival
-- (d2a: dispatch -> on scene). Fire/EMS = all calls; police = 911 calls only.
--
-- Levels: {month, year} x {area, citywide} x {service (fire) | priority (police), all}.
-- Only combinations with calls get a row (no row = no calls in that combination).
--
-- Per call and metric, from the Gold facts only:
--   in both       = both timestamps exist (has_*)
--   invalid order = both exist, order not valid
--   zero          = both exist, order valid, duration 0 s
--   used          = both exist, order valid, duration > 0 s
-- median_s / p90_s are computed over the used durations only (zeros are counted, not used).
-- median_s / p90_s are rounded to 1 decimal.
-- Police priorities 'Other' and 'I' count only in the 'All' rows and get no rows of their own.

{% set tz = var('source_timezone') %}
{% set min_sample = var('response_time_min_sample') %}

with calls as (
    select department, area, service_source_value as service, null::text as priority,
           received_utc,
           has_call_to_arrival, is_call_to_arrival_order_valid, call_to_arrival_s,
           has_dispatch_to_arrival, is_dispatch_to_arrival_order_valid, dispatch_to_arrival_s
    from {{ ref('fct_fire_call') }}
    union all
    select department, area, 'All'::text as service, priority_final as priority,
           received_utc,
           has_call_to_arrival, is_call_to_arrival_order_valid, call_to_arrival_s,
           has_dispatch_to_arrival, is_dispatch_to_arrival_order_valid, dispatch_to_arrival_s
    from {{ ref('fct_police_call') }}
    where is_911_call
),

-- latest received local date per department, over all rows of its fact
-- (police: every call kind, before the 911 filter)
latest as (
    select 'Fire/EMS'::text as department,
           (max(received_utc) at time zone '{{ tz }}')::date as latest_local_date
    from {{ ref('fct_fire_call') }}
    union all
    select 'Police'::text,
           (max(received_utc) at time zone '{{ tz }}')::date
    from {{ ref('fct_police_call') }}
),

per_call as (
    select
        c.department, c.area, c.service, c.priority,
        p.period_type, p.period_start,

        c.has_call_to_arrival                                              as c2a_in_both,
        (c.has_call_to_arrival and c.is_call_to_arrival_order_valid = false)    as c2a_invalid_order,
        (c.has_call_to_arrival and c.is_call_to_arrival_order_valid is true
         and c.call_to_arrival_s = 0)                                      as c2a_zero,
        case when c.has_call_to_arrival and c.is_call_to_arrival_order_valid is true
              and c.call_to_arrival_s > 0 then c.call_to_arrival_s end     as c2a_used_s,

        c.has_dispatch_to_arrival                                          as d2a_in_both,
        (c.has_dispatch_to_arrival and c.is_dispatch_to_arrival_order_valid = false) as d2a_invalid_order,
        (c.has_dispatch_to_arrival and c.is_dispatch_to_arrival_order_valid is true
         and c.dispatch_to_arrival_s = 0)                                  as d2a_zero,
        case when c.has_dispatch_to_arrival and c.is_dispatch_to_arrival_order_valid is true
              and c.dispatch_to_arrival_s > 0 then c.dispatch_to_arrival_s end as d2a_used_s
    from calls c
    cross join lateral (
        select (c.received_utc at time zone '{{ tz }}') as received_local
    ) l
    cross join lateral (
        values ('month'::text, date_trunc('month', l.received_local)::date),
               ('year'::text,  date_trunc('year',  l.received_local)::date)
    ) p(period_type, period_start)
),

{% set measures %}
        count(*)                                             as n_total,
        count(*) filter (where c2a_in_both)                  as c2a_n_both,
        count(*) filter (where c2a_invalid_order)            as c2a_n_invalid_order,
        count(*) filter (where c2a_zero)                     as c2a_n_zero,
        count(c2a_used_s)                                    as c2a_n_used,
        round(percentile_cont(0.5) within group (order by c2a_used_s)::numeric, 1) as c2a_median_s,
        round(percentile_cont(0.9) within group (order by c2a_used_s)::numeric, 1) as c2a_p90_s,
        count(*) filter (where d2a_in_both)                  as d2a_n_both,
        count(*) filter (where d2a_invalid_order)            as d2a_n_invalid_order,
        count(*) filter (where d2a_zero)                     as d2a_n_zero,
        count(d2a_used_s)                                    as d2a_n_used,
        round(percentile_cont(0.5) within group (order by d2a_used_s)::numeric, 1) as d2a_median_s,
        round(percentile_cont(0.9) within group (order by d2a_used_s)::numeric, 1) as d2a_p90_s
{% endset %}

fire as (
    select
        department, period_type, period_start,
        case when grouping(area) = 1 then 'Citywide' else area end        as area,
        case when grouping(service) = 1 then 'All' else service end       as service,
        null::text                                                        as priority,
        period_type
          || case when grouping(area) = 1 then '_citywide' else '_area' end
          || case when grouping(service) = 1 then '_all' else '_service' end as level,
        {{ measures }}
    from per_call
    where department = 'Fire/EMS'
    group by department, period_type, period_start,
        grouping sets ((area, service), (area), (service), ())
),

police as (
    select
        department, period_type, period_start,
        case when grouping(area) = 1 then 'Citywide' else area end        as area,
        'All'::text                                                       as service,
        case when grouping(priority) = 1 then 'All' else priority end     as priority,
        period_type
          || case when grouping(area) = 1 then '_citywide' else '_area' end
          || case when grouping(priority) = 1 then '_all' else '_priority' end as level,
        {{ measures }}
    from per_call
    where department = 'Police'
    group by department, period_type, period_start,
        grouping sets ((area, priority), (area), (priority), ())
    -- 'Other' and 'I' are aggregated into the 'All' rows; only their own grouped rows are dropped
    having not (grouping(priority) = 0 and priority in ('Other', 'I'))
),

agg as (
    select * from fire
    union all
    select * from police
)

select
    a.department::text                                       as department,
    a.level::text                                            as level,
    a.period_type::text                                      as period_type,
    a.period_start::date                                     as period_start,
    a.area::text                                             as area,
    a.service::text                                          as service,
    (case when a.service = 'All' then 'All' else s.service_name end)::text as service_name,
    a.priority::text                                         as priority,
    coalesce(
        (case when a.period_type = 'month'
              then (a.period_start + interval '1 month' - interval '1 day')::date
              else (a.period_start + interval '1 year'  - interval '1 day')::date
         end) < lt.latest_local_date,
        false)::boolean                                      as is_period_complete,
    a.n_total::integer                                       as n_total,

    a.c2a_n_both::integer                                    as c2a_n_both,
    a.c2a_n_invalid_order::integer                           as c2a_n_invalid_order,
    a.c2a_n_zero::integer                                    as c2a_n_zero,
    a.c2a_n_used::integer                                    as c2a_n_used,
    round(100.0 * a.c2a_n_both / a.n_total, 2)::numeric      as c2a_coverage_pct,
    a.c2a_median_s::numeric                                  as c2a_median_s,
    a.c2a_p90_s::numeric                                     as c2a_p90_s,
    (a.c2a_n_used < {{ min_sample }})::boolean               as c2a_is_small_sample,

    a.d2a_n_both::integer                                    as d2a_n_both,
    a.d2a_n_invalid_order::integer                           as d2a_n_invalid_order,
    a.d2a_n_zero::integer                                    as d2a_n_zero,
    a.d2a_n_used::integer                                    as d2a_n_used,
    round(100.0 * a.d2a_n_both / a.n_total, 2)::numeric      as d2a_coverage_pct,
    a.d2a_median_s::numeric                                  as d2a_median_s,
    a.d2a_p90_s::numeric                                     as d2a_p90_s,
    (a.d2a_n_used < {{ min_sample }})::boolean               as d2a_is_small_sample
from agg a
left join latest lt on lt.department = a.department
left join {{ ref('dim_service') }} s on s.department = a.department
                                    and s.source_value = a.service
