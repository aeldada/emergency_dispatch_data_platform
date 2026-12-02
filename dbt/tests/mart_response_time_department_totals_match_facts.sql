-- department totals (Citywide, service All, police priority All) equal the facts
-- recomputed per period and metric (median and p90 rounded to 1 decimal);
-- police = all 911 calls, priorities Other and I included
{% set tz = var('source_timezone') %}
with calls as (
    select department, received_utc at time zone '{{ tz }}' as received_local,
           has_call_to_arrival, is_call_to_arrival_order_valid, call_to_arrival_s,
           has_dispatch_to_arrival, is_dispatch_to_arrival_order_valid, dispatch_to_arrival_s
    from {{ ref('fct_fire_call') }}
    union all
    select department, received_utc at time zone '{{ tz }}',
           has_call_to_arrival, is_call_to_arrival_order_valid, call_to_arrival_s,
           has_dispatch_to_arrival, is_dispatch_to_arrival_order_valid, dispatch_to_arrival_s
    from {{ ref('fct_police_call') }}
    where onview_flag = 'N'
),
{% for pt in ['month', 'year'] %}
f_{{ pt }} as (
    select department, '{{ pt }}'::text as period_type,
           date_trunc('{{ pt }}', received_local)::date as period_start,
           count(*) as n_total,
           count(*) filter (where has_call_to_arrival) as c2a_n_both,
           count(*) filter (where has_call_to_arrival and not is_call_to_arrival_order_valid) as c2a_n_invalid_order,
           count(*) filter (where has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s = 0) as c2a_n_zero,
           count(*) filter (where has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s > 0) as c2a_n_used,
           round(percentile_cont(0.5) within group (order by call_to_arrival_s)
               filter (where has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s > 0)::numeric, 1) as c2a_median_s,
           round(percentile_cont(0.9) within group (order by call_to_arrival_s)
               filter (where has_call_to_arrival and is_call_to_arrival_order_valid and call_to_arrival_s > 0)::numeric, 1) as c2a_p90_s,
           count(*) filter (where has_dispatch_to_arrival) as d2a_n_both,
           count(*) filter (where has_dispatch_to_arrival and not is_dispatch_to_arrival_order_valid) as d2a_n_invalid_order,
           count(*) filter (where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s = 0) as d2a_n_zero,
           count(*) filter (where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s > 0) as d2a_n_used,
           round(percentile_cont(0.5) within group (order by dispatch_to_arrival_s)
               filter (where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s > 0)::numeric, 1) as d2a_median_s,
           round(percentile_cont(0.9) within group (order by dispatch_to_arrival_s)
               filter (where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid and dispatch_to_arrival_s > 0)::numeric, 1) as d2a_p90_s
    from calls
    group by 1, 2, 3
),
{% endfor %}
f as (select * from f_month union all select * from f_year),
m as (
    select department, period_type, period_start, n_total,
           c2a_n_both, c2a_n_invalid_order, c2a_n_zero, c2a_n_used, c2a_median_s, c2a_p90_s,
           d2a_n_both, d2a_n_invalid_order, d2a_n_zero, d2a_n_used, d2a_median_s, d2a_p90_s
    from {{ ref('mart_response_time') }}
    where area = 'Citywide' and service = 'All'
      and (department = 'Fire/EMS' or priority = 'All')
)
select coalesce(f.department, m.department) as department,
       coalesce(f.period_type, m.period_type) as period_type,
       coalesce(f.period_start, m.period_start) as period_start
from f
full outer join m using (department, period_type, period_start)
where m.n_total is distinct from f.n_total
   or m.c2a_n_both is distinct from f.c2a_n_both
   or m.c2a_n_invalid_order is distinct from f.c2a_n_invalid_order
   or m.c2a_n_zero is distinct from f.c2a_n_zero
   or m.c2a_n_used is distinct from f.c2a_n_used
   or m.c2a_median_s is distinct from f.c2a_median_s
   or m.c2a_p90_s is distinct from f.c2a_p90_s
   or m.d2a_n_both is distinct from f.d2a_n_both
   or m.d2a_n_invalid_order is distinct from f.d2a_n_invalid_order
   or m.d2a_n_zero is distinct from f.d2a_n_zero
   or m.d2a_n_used is distinct from f.d2a_n_used
   or m.d2a_median_s is distinct from f.d2a_median_s
   or m.d2a_p90_s is distinct from f.d2a_p90_s
