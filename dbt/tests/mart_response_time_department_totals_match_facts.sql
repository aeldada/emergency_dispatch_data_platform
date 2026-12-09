-- department totals (Citywide, service All, police priority All) equal the facts
-- recomputed per period and metric (median and p90 rounded to 1 decimal);
-- police = all 911 calls, priorities Other and I included.
-- A call with both times in the wrong order is counted only in n_total and in the
-- metric's n_excluded_invalid_order.
{% set tz = var('source_timezone') %}
{% set metrics = [('c2a', 'call_to_arrival'), ('d2a', 'dispatch_to_arrival')] %}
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
           count(*) as n_total
           {%- for m, name in metrics %},
           count(*) filter (where has_{{ name }} and not is_{{ name }}_order_valid) as {{ m }}_n_excluded_invalid_order,
           count(*) filter (where not (has_{{ name }} and not is_{{ name }}_order_valid)) as {{ m }}_n_total,
           count(*) filter (where has_{{ name }} and is_{{ name }}_order_valid) as {{ m }}_n_both,
           count(*) filter (where has_{{ name }} and is_{{ name }}_order_valid and {{ name }}_s = 0) as {{ m }}_n_zero,
           count(*) filter (where has_{{ name }} and is_{{ name }}_order_valid and {{ name }}_s > 0) as {{ m }}_n_used,
           round(percentile_cont(0.5) within group (order by {{ name }}_s)
               filter (where has_{{ name }} and is_{{ name }}_order_valid and {{ name }}_s > 0)::numeric, 1) as {{ m }}_median_s,
           round(percentile_cont(0.9) within group (order by {{ name }}_s)
               filter (where has_{{ name }} and is_{{ name }}_order_valid and {{ name }}_s > 0)::numeric, 1) as {{ m }}_p90_s
           {%- endfor %}
    from calls
    group by 1, 2, 3
),
{% endfor %}
f as (select * from f_month union all select * from f_year),
m as (
    select *
    from {{ ref('mart_response_time') }}
    where area = 'Citywide' and service = 'All'
      and (department = 'Fire/EMS' or priority = 'All')
)
{% set cols = ['n_total'] %}
{% for m, name in metrics %}
  {% for c in ['n_excluded_invalid_order', 'n_total', 'n_both', 'n_zero', 'n_used', 'median_s', 'p90_s'] %}
    {% do cols.append(m ~ '_' ~ c) %}
  {% endfor %}
{% endfor %}
select coalesce(f.department, m.department) as department,
       coalesce(f.period_type, m.period_type) as period_type,
       coalesce(f.period_start, m.period_start) as period_start
from f
full outer join m using (department, period_type, period_start)
where {% for c in cols %}m.{{ c }} is distinct from f.{{ c }}{{ '\n   or ' if not loop.last }}{% endfor %}
