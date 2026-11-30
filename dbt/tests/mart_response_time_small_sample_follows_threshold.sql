-- is_small_sample is true exactly when n_used is below var response_time_min_sample
select *
from {{ ref('mart_response_time') }}
where c2a_is_small_sample is distinct from (c2a_n_used < {{ var('response_time_min_sample') }})
   or d2a_is_small_sample is distinct from (d2a_n_used < {{ var('response_time_min_sample') }})
