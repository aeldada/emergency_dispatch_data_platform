"""Airflow task callbacks that own the run-log attempt lifecycle (Stage 11, H3).

Attached to every task of dispatch_pipeline (see run_log_callbacks). They run in Airflow's
own Python inside the task process, so this module and what it imports use only the
standard library (driver: psycopg2 from the Airflow image, see run_log.pg_connect).

  on_execute_callback  → row (run_id, task_id, source, try_number), status 'running'
  on_success_callback  → same row: 'success', end time, duration
  on_retry_callback    → same row: 'up_for_retry', end time, duration, short error
  on_failure_callback  → same row: 'failed', end time, duration, short error
A retry is a new attempt (try_number + 1) and therefore a new row; attempt 1 stays.

X1: a failed write logs one JSON error line and the task goes on (RunLog swallows it;
Airflow would also catch it, task_runner._run_task_state_change_callbacks).
X2: a hard-killed task (SIGKILL, OOM, container stop) may run no callback; its row can
stay 'running'. Airflow's own task history is the fallback for those cases.
"""

from src.ops.run_log import ALL, RunLog, utc_now

STATUS_BY_KIND = {
    "on_execute_callback": "running",
    "on_success_callback": "success",
    "on_retry_callback": "up_for_retry",
    "on_failure_callback": "failed",
}


class RunLogCallback:
    """One callback for one kind and one task source; callable with Airflow's context."""

    def __init__(self, kind, source=ALL, run_log=None):
        if kind not in STATUS_BY_KIND:
            raise ValueError(f"unknown callback kind {kind}")
        self.kind = kind
        self.source = source
        self._run_log = run_log

    def __repr__(self):
        return f"RunLogCallback({self.kind!r}, source={self.source!r})"

    def __call__(self, context):
        run_log = self._run_log or RunLog()
        ti = context["ti"]
        key = {"run_id": context.get("run_id") or ti.run_id, "step": ti.task_id,
               "source": self.source, "attempt": ti.try_number}
        started_at = getattr(ti, "start_date", None)
        if self.kind == "on_execute_callback":
            run_log.start_attempt(key, started_at=started_at or utc_now())
        else:
            error = context.get("exception") if self.kind != "on_success_callback" else None
            run_log.end_attempt(key, STATUS_BY_KIND[self.kind], started_at=started_at,
                                ended_at=utc_now(), error=error)


def run_log_callbacks(source=ALL):
    """Operator keyword arguments: the four run-log callbacks for a task of `source`."""
    return {kind: [RunLogCallback(kind, source)] for kind in STATUS_BY_KIND}
