-- every row has at least one call
select *
from {{ ref('mart_response_time') }}
where n_total is null or n_total <= 0
