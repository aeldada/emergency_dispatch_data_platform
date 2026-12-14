-- Row counts per layer and table, one column per data source, for the newest run with stored
-- counts (ops.pipeline_run_row_count; a run still in progress has none yet). Raw files and
-- bronze loads are the rows of this run; bronze total, silver, quarantine and marts are table
-- totals. Quarantine is summed over its rules (the rules are on the quarantine card).
with run as (
    select run_id
    from ops.pipeline_run_row_count
    order by measured_at_utc desc
    limit 1
),
counts as (
    select
        c.*,
        case c.layer when 'raw_s3' then 1 when 'bronze_load' then 2 when 'bronze_total' then 3
                     when 'silver' then 4 when 'quarantine' then 5 when 'marts' then 6 end as layer_order,
        case c.layer when 'raw_s3' then 'Raw files (S3), this run'
                     when 'bronze_load' then 'Bronze, loaded this run'
                     when 'bronze_total' then 'Bronze, total'
                     when 'silver' then 'Silver'
                     when 'quarantine' then 'Quarantine'
                     when 'marts' then 'Marts' end                                         as layer_name,
        case when c.layer = 'raw_s3' then 's3:raw/<source>'
             when c.layer in ('bronze_load', 'bronze_total') then 'bronze.<source>_raw'
             else c.table_name end                                                         as table_label
    from ops.pipeline_run_row_count c
    join run r on r.run_id = c.run_id
)
select
    layer_name                                                    as layer,
    table_label                                                   as table_name,
    sum(row_count) filter (where source = 'fire_ems')             as fire_ems,
    sum(row_count) filter (where source = 'police')               as police,
    sum(row_count) filter (where source = 'weather_history')      as weather_history,
    sum(row_count) filter (where source = 'weather_forecast')     as weather_forecast,
    case when bool_and(built_in_run) then 'yes'
         when not bool_and(built_in_run) then 'no' end            as built_in_run
from counts
group by layer_order, layer_name, table_label
order by layer_order, table_label
