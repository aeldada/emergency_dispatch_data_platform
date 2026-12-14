-- The runs that the rows per layer, quarantine and dbt results cards show: the newest run
-- with stored row counts (ops.pipeline_run_row_count) and the newest run with stored
-- dbt_build results (ops.dbt_node_result). A run in progress has neither yet.
-- Run = run type and the time in the Airflow run id (UTC).
select
    (select split_part(run_id, '__', 1) || ' ' || substr(split_part(run_id, '__', 2), 1, 16)
     from ops.pipeline_run_row_count order by measured_at_utc desc limit 1)          as counts_run,
    (select split_part(run_id, '__', 1) || ' ' || substr(split_part(run_id, '__', 2), 1, 16)
     from ops.dbt_node_result where step = 'dbt_build'
     order by recorded_at_utc desc limit 1)                                          as dbt_results_run
