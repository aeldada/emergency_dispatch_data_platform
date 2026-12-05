"""Which Airflow attempt a pipeline step belongs to (Stage 11, shared ID).

The DAG passes Airflow's own run_id and try_number to every BashOperator:
  PIPELINE_RUN_ID   = {{ run_id }}          (canonical run id, e.g. scheduled__2026-12-03T14:30:00+00:00)
  PIPELINE_ATTEMPT  = {{ ti.try_number }}   (1 on the first attempt, 2 on the retry)
  PIPELINE_STEP     = the task_id
A run by hand has no PIPELINE_RUN_ID: JSON log lines only, no run-log row (owner decision 8).
"""

import os
from typing import NamedTuple, Optional


class StepContext(NamedTuple):
    run_id: Optional[str]
    step: Optional[str]
    attempt: Optional[int]

    @property
    def in_airflow(self):
        return bool(self.run_id and self.step and self.attempt)


def step_context(env=None):
    """StepContext from the environment; fields are None outside Airflow."""
    env = os.environ if env is None else env
    attempt = env.get("PIPELINE_ATTEMPT")
    try:
        attempt = int(attempt) if attempt else None
    except ValueError:
        attempt = None
    return StepContext(env.get("PIPELINE_RUN_ID") or None, env.get("PIPELINE_STEP") or None, attempt)
