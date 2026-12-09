-- the counts summed over the area rows (Unknown included, Citywide never) equal the
-- Citywide row with the same department, period, service and priority
{% set cols = ['n_total',
               'c2a_n_excluded_invalid_order', 'c2a_n_total', 'c2a_n_both', 'c2a_n_zero', 'c2a_n_used',
               'd2a_n_excluded_invalid_order', 'd2a_n_total', 'd2a_n_both', 'd2a_n_zero', 'd2a_n_used'] %}
with areas as (
    select department, period_type, period_start, service, coalesce(priority, '-') as priority,
           {% for c in cols %}sum({{ c }}) as {{ c }}{{ ',' if not loop.last }}{% endfor %}
    from {{ ref('mart_response_time') }}
    where area <> 'Citywide'
    group by 1, 2, 3, 4, 5
),
citywide as (
    select department, period_type, period_start, service, coalesce(priority, '-') as priority,
           {% for c in cols %}{{ c }}{{ ',' if not loop.last }}{% endfor %}
    from {{ ref('mart_response_time') }}
    where area = 'Citywide'
)
select coalesce(a.department, c.department) as department,
       coalesce(a.period_type, c.period_type) as period_type,
       coalesce(a.period_start, c.period_start) as period_start,
       coalesce(a.service, c.service) as service,
       coalesce(a.priority, c.priority) as priority
from areas a
full outer join citywide c using (department, period_type, period_start, service, priority)
where {% for c in cols %}a.{{ c }} is distinct from c.{{ c }}{{ ' or ' if not loop.last }}{% endfor %}
