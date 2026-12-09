-- fire/EMS: the counts summed over the individual service rows (Unmapped included,
-- 'All' never) equal the service 'All' row with the same period and area
{% set cols = ['n_total',
               'c2a_n_excluded_invalid_order', 'c2a_n_total', 'c2a_n_both', 'c2a_n_zero', 'c2a_n_used',
               'd2a_n_excluded_invalid_order', 'd2a_n_total', 'd2a_n_both', 'd2a_n_zero', 'd2a_n_used'] %}
with services as (
    select period_type, period_start, area,
           {% for c in cols %}sum({{ c }}) as {{ c }}{{ ',' if not loop.last }}{% endfor %}
    from {{ ref('mart_response_time') }}
    where department = 'Fire/EMS' and service <> 'All'
    group by 1, 2, 3
),
all_services as (
    select period_type, period_start, area,
           {% for c in cols %}{{ c }}{{ ',' if not loop.last }}{% endfor %}
    from {{ ref('mart_response_time') }}
    where department = 'Fire/EMS' and service = 'All'
)
select coalesce(s.period_type, a.period_type) as period_type,
       coalesce(s.period_start, a.period_start) as period_start,
       coalesce(s.area, a.area) as area
from services s
full outer join all_services a using (period_type, period_start, area)
where {% for c in cols %}s.{{ c }} is distinct from a.{{ c }}{{ ' or ' if not loop.last }}{% endfor %}
