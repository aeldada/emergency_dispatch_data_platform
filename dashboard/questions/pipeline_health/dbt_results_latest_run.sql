-- dbt results per step and node type for the newest run whose dbt_build results are stored
-- (ops.dbt_node_result; dbt writes them when the call ends, so a run in progress has none),
-- latest attempt of each step. passed = success (models, seeds) or pass (tests).
with run as (
    select run_id
    from ops.dbt_node_result
    where step = 'dbt_build'
    order by recorded_at_utc desc
    limit 1
),
latest_attempt as (
    select n.*
    from ops.dbt_node_result n
    join run r on r.run_id = n.run_id
    where n.attempt = (select max(a.attempt) from ops.dbt_node_result a
                       where a.run_id = n.run_id and a.step = n.step)
)
select
    step,
    resource_type                                                as node_type,
    count(*) filter (where status in ('success', 'pass'))        as passed,
    count(*) filter (where status = 'warn')                      as warned,
    count(*) filter (where status = 'fail')                      as failed,
    count(*) filter (where status = 'error')                     as errored,
    count(*) filter (where status = 'skipped')                   as skipped,
    count(*)                                                     as nodes
from latest_attempt
group by step, resource_type
order by case step when 'dbt_bronze_checks' then 1 when 'dbt_build' then 2 else 3 end, resource_type
