-- per metric: n_both = n_invalid_order + n_zero + n_used, and n_both <= n_total
select *
from {{ ref('mart_response_time') }}
where c2a_n_both <> c2a_n_invalid_order + c2a_n_zero + c2a_n_used
   or d2a_n_both <> d2a_n_invalid_order + d2a_n_zero + d2a_n_used
   or c2a_n_both > n_total
   or d2a_n_both > n_total
