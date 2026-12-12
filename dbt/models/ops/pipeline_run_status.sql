{#
  ops.pipeline_run_status, a view: the status of every pipeline run (ok, warning, running,
  failed) with its reasons, judged from ops.run_log and ops.dbt_node_result only. The rules
  are in macros/pipeline_run_status.sql, shared with ops.pipeline_status.
#}

{{ pipeline_run_status_rows() }}
