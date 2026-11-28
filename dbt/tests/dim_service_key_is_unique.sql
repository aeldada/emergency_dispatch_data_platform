-- department + source_value identifies exactly one service.
-- Returns repeated keys; passes with 0 rows.
select department, source_value, count(*) as n
from {{ ref('dim_service') }}
group by department, source_value
having count(*) > 1
