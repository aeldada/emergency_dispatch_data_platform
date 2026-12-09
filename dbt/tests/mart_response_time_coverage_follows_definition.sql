-- coverage_pct = round(100 * n_both / metric n_total, 2), NULL when the metric has no valid call
select *
from {{ ref('mart_response_time') }}
where c2a_coverage_pct is distinct from round(100.0 * c2a_n_both / nullif(c2a_n_total, 0), 2)
   or d2a_coverage_pct is distinct from round(100.0 * d2a_n_both / nullif(d2a_n_total, 0), 2)
