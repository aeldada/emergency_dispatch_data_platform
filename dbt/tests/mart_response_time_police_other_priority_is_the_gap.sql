-- police: priority All minus (A + B + C) equals the 911 calls with priority Other or I in the
-- facts, for every period and area (Citywide included); 0 when the facts have none
{% set tz = var('source_timezone') %}
{% set cols = ['n_total',
               'c2a_n_excluded_invalid_order', 'c2a_n_total', 'c2a_n_both', 'c2a_n_zero', 'c2a_n_used',
               'd2a_n_excluded_invalid_order', 'd2a_n_total', 'd2a_n_both', 'd2a_n_zero', 'd2a_n_used'] %}
with gap as (
    select period_type, period_start, area,
           {% for c in cols %}sum(case when priority = 'All' then {{ c }} else -{{ c }} end) as {{ c }}{{ ',' if not loop.last }}{% endfor %}
    from {{ ref('mart_response_time') }}
    where department = 'Police' and priority in ('All', 'A', 'B', 'C')
    group by 1, 2, 3
),
other_calls as (
    select received_utc at time zone '{{ tz }}' as received_local, area,
           (has_call_to_arrival and not is_call_to_arrival_order_valid) as c2a_excluded,
           (has_call_to_arrival and is_call_to_arrival_order_valid) as c2a_both,
           (has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s = 0) as c2a_zero,
           (has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s > 0) as c2a_used,
           (has_dispatch_to_arrival and not is_dispatch_to_arrival_order_valid) as d2a_excluded,
           (has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid) as d2a_both,
           (has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s = 0) as d2a_zero,
           (has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s > 0) as d2a_used
    from {{ ref('fct_police_call') }}
    where onview_flag = 'N' and priority_final in ('Other', 'I')
),
other_by_period as (
    select p.period_type, p.period_start, o.*
    from other_calls o
    cross join lateral (values ('month'::text, date_trunc('month', o.received_local)::date),
                               ('year'::text,  date_trunc('year',  o.received_local)::date)) p(period_type, period_start)
),
other as (
    select period_type, period_start, coalesce(area, 'Citywide') as area,
           count(*) as n_total,
           count(*) filter (where c2a_excluded) as c2a_n_excluded_invalid_order,
           count(*) filter (where c2a_excluded is not true) as c2a_n_total,
           count(*) filter (where c2a_both) as c2a_n_both,
           count(*) filter (where c2a_zero) as c2a_n_zero,
           count(*) filter (where c2a_used) as c2a_n_used,
           count(*) filter (where d2a_excluded) as d2a_n_excluded_invalid_order,
           count(*) filter (where d2a_excluded is not true) as d2a_n_total,
           count(*) filter (where d2a_both) as d2a_n_both,
           count(*) filter (where d2a_zero) as d2a_n_zero,
           count(*) filter (where d2a_used) as d2a_n_used
    from other_by_period
    group by period_type, period_start, grouping sets ((area), ())
)
select g.period_type, g.period_start, g.area
from gap g
left join other o using (period_type, period_start, area)
where {% for c in cols %}g.{{ c }} <> coalesce(o.{{ c }}, 0){{ ' or ' if not loop.last }}{% endfor %}
union all
-- every Other combination in the facts lies inside a mart combination
select o.period_type, o.period_start, o.area
from other o
left join gap g using (period_type, period_start, area)
where g.area is null
