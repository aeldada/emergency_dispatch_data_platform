-- raw_s3 and bronze_load equal rows_out in ops.run_log of the same run, latest attempt
-- of the ingest step (raw_s3) or of the loader's per-source row (bronze_load). Checked
-- for every stored run. Null on both sides (run without run-log rows) is a match.
-- Passes with 0 rows.
with latest as (
    select run_id, step, source, rows_out
    from (
        select run_id, step, source, rows_out,
               row_number() over (partition by run_id, step, source order by attempt desc) as recency
        from {{ source('ops', 'run_log') }}
    ) r
    where recency = 1
)

select c.run_id, c.layer, c.source, c.row_count, l.rows_out
from {{ ref('pipeline_run_row_count') }} as c
left join latest as l
    on  l.run_id = c.run_id
    and l.source = c.source
    and l.step = case c.layer when 'raw_s3' then 'ingest_' || c.source else 'load_to_postgres' end
where c.layer in ('raw_s3', 'bronze_load')
  and c.row_count is distinct from l.rows_out
