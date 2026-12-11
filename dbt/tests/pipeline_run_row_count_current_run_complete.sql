-- The run just counted has every expected row: 4 sources x (raw_s3, bronze_load,
-- bronze_total), 5 Silver tables, 4 marts x 2 departments, 9 quarantine rules. Every
-- table_total count is filled and not negative; loaded_in_run counts are null only when
-- the run has no run-log row (run by hand). Lists missing layers and bad counts.
-- Passes with 0 rows.
{%- set run_id = env_var('PIPELINE_RUN_ID', 'manual') %}
with expected as (
    select * from (values ('raw_s3', 4), ('bronze_load', 4), ('bronze_total', 4),
                          ('silver', 5), ('marts', 8), ('quarantine', 9)) as e(layer, rows_expected)
),

stored as (
    select * from {{ ref('pipeline_run_row_count') }} where run_id = '{{ run_id }}'
),

has_run_log as (
    select exists (select 1 from {{ source('ops', 'run_log') }} where run_id = '{{ run_id }}') as yes
)

select e.layer, e.rows_expected, count(s.layer) as rows_found, 'rows per layer' as problem
from expected as e
left join stored as s on s.layer = e.layer
group by 1, 2
having count(s.layer) <> e.rows_expected

union all

select s.layer, null, null, 'count missing or negative: ' || s.table_name
from stored as s
where (s.count_kind = 'table_total' and (s.row_count is null or s.row_count < 0))
   or (s.count_kind = 'loaded_in_run' and s.row_count < 0)
   or (s.count_kind = 'loaded_in_run' and s.row_count is null and (select yes from has_run_log))
