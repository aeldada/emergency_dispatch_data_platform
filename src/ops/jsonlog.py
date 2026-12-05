"""Minimal JSON log lines for the pipeline steps (Stage 11, H4; closes D-41).

One JSON object per line on stdout, so it lands in the Airflow task log next to the
existing plain output (which stays unchanged in this stage). Fields on every line:
  ts, level, run_id, attempt, step, source, event, message
plus optional fields of the event (e.g. rows_out, api_calls, reason).
run_id, attempt and step come from the environment Airflow sets on every task
(PIPELINE_RUN_ID, PIPELINE_ATTEMPT, PIPELINE_STEP); they are null in a manual run.
"""

import json
import logging
import sys
from datetime import datetime, timezone

from src.ops.context import StepContext, step_context

REQUIRED_FIELDS = ("ts", "level", "run_id", "attempt", "step", "source", "event", "message")
LOGGER_NAME = "pipeline.json"


class JsonFormatter(logging.Formatter):
    """LogRecord → one JSON line with the required fields first, then the extras."""

    def format(self, record):
        ctx = getattr(record, "ctx", None) or StepContext(None, None, None)
        line = {
            "ts": datetime.fromtimestamp(record.created, timezone.utc)
                          .isoformat(timespec="milliseconds").replace("+00:00", "Z"),
            "level": record.levelname,
            "run_id": ctx.run_id,
            "attempt": ctx.attempt,
            "step": ctx.step,
            "source": getattr(record, "source", None),
            "event": getattr(record, "event", None),
            "message": record.getMessage(),
        }
        for key, value in (getattr(record, "fields", None) or {}).items():
            if key not in line:                     # never overwrite a required field
                line[key] = value
        return json.dumps(line, default=str)


class _StdoutHandler(logging.Handler):
    """Writes to the current sys.stdout at emit time (works with redirected stdout)."""

    def emit(self, record):
        try:
            sys.stdout.write(self.format(record) + "\n")
            sys.stdout.flush()
        except Exception:
            self.handleError(record)


def get_logger():
    """The JSON logger: own handler, no propagation (the root logger's plain format
    used by the loader must not print the same event a second time)."""
    logger = logging.getLogger(LOGGER_NAME)
    if not logger.handlers:
        handler = _StdoutHandler()
        handler.setFormatter(JsonFormatter())
        logger.addHandler(handler)
        logger.setLevel(logging.INFO)
        logger.propagate = False
    return logger


def log_event(event, message, *, source=None, level="INFO", ctx=None, **fields):
    """Emit one JSON line. Never raises: logging must not fail a pipeline step."""
    try:
        get_logger().log(
            getattr(logging, level),
            message,
            extra={"event": event, "source": source, "fields": fields,
                   "ctx": ctx if ctx is not None else step_context()},
        )
    except Exception:                               # pragma: no cover - last resort
        pass
