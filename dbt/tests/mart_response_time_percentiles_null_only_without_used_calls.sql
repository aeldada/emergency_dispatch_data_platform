-- median and p90 are NULL exactly when n_used = 0; otherwise median <= p90
select *
from {{ ref('mart_response_time') }}
where (c2a_median_s is null) <> (c2a_n_used = 0)
   or (c2a_p90_s is null)    <> (c2a_n_used = 0)
   or c2a_median_s > c2a_p90_s
   or (d2a_median_s is null) <> (d2a_n_used = 0)
   or (d2a_p90_s is null)    <> (d2a_n_used = 0)
   or d2a_median_s > d2a_p90_s
