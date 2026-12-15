-- Quarantined rows per data source and rule for the newest run with stored counts, the same
-- run as the rows per layer card (ops.pipeline_run_row_count, layer quarantine; table totals).
with run as (
    select run_id
    from ops.pipeline_run_row_count
    order by measured_at_utc desc
    limit 1
)
select
    c.source,
    c.rule_code,
    c.rule_description,
    c.row_count
from ops.pipeline_run_row_count c
join run r on r.run_id = c.run_id
where c.layer = 'quarantine'
order by c.source, c.rule_code
