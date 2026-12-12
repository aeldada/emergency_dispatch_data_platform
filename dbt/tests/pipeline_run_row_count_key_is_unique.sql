-- One row per run x layer x source x table x quarantine rule. Passes with 0 rows.
select run_id, layer, source, table_name, coalesce(rule_code, '') as rule_code, count(*) as rows_found
from {{ ref('pipeline_run_row_count') }}
group by 1, 2, 3, 4, 5
having count(*) > 1
