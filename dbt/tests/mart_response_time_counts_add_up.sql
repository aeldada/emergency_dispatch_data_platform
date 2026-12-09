-- per metric: n_total = n_excluded_invalid_order + metric n_total,
-- n_both = n_zero + n_used, and n_both <= metric n_total
select *
from {{ ref('mart_response_time') }}
where n_total <> c2a_n_excluded_invalid_order + c2a_n_total
   or n_total <> d2a_n_excluded_invalid_order + d2a_n_total
   or c2a_n_both <> c2a_n_zero + c2a_n_used
   or d2a_n_both <> d2a_n_zero + d2a_n_used
   or c2a_n_both > c2a_n_total
   or d2a_n_both > d2a_n_total
