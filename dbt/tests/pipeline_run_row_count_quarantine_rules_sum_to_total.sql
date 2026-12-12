-- For the run just counted, the rule counts of each source add up to the rows of its
-- quarantine table (no rule missing, none counted twice). Passes with 0 rows.
with stored as (
    select source, sum(row_count) as rule_sum
    from {{ ref('pipeline_run_row_count') }}
    where run_id = '{{ env_var("PIPELINE_RUN_ID", "manual") }}'
      and layer = 'quarantine'
    group by 1
),

actual as (
    select 'police' as source, count(*) as table_rows from {{ ref('police_call_quarantine') }}
    union all
    select 'fire_ems', count(*) from {{ ref('fire_ems_quarantine') }}
)

select a.source, s.rule_sum, a.table_rows
from actual as a
left join stored as s on s.source = a.source
where s.rule_sum is distinct from a.table_rows
