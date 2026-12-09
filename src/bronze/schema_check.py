"""Source schema check at ingest: the columns of each fetched batch against the expected
list in config/config.yaml (section expected_columns).

A batch is what one window returns: one incremental run, one backfill month, the undated
rows (SODA), or one API answer (weather).

  key column missing      a key column is absent from every row of a page: SchemaError
                          before that page is written, so no file for it, no manifest and
                          no watermark move
  non-key column missing  an expected non-key column is absent from every row of the whole
                          batch: warning
  column added            a column outside the expected list appears in the batch: warning

The SODA API leaves empty fields out of each row, so a column counts as missing only
when no row of the page (key) or of the batch (non-key) has it; a single row without it
is normal. A page or batch with zero rows is not checked.

The undated backfill window (rows without a call date, kept for quarantine) requires
only the source's undated_key list when config has one, otherwise every key column
except the call date column.

A warning is one JSON log line (event schema_warning) and one entry in warning_text,
which the ingest step writes to ops.run_log.schema_warnings. Data types are not checked.

Weather rows are built by our own code (weather_ingest.to_rows), so the weather check
looks at the API answer's hourly arrays; its key columns are 'time' and
weather.hourly_variables.
"""

from src.ops.jsonlog import log_event

WARNING_MAX_CHARS = 500
WEATHER_SOURCES = ("weather_history", "weather_forecast")
WEATHER_TIME_COLUMN = "time"


class SchemaError(Exception):
    """A key column is missing from a fetched page: stop the task, write nothing."""


class SchemaCheck:
    """Expected columns of one source, plus the warnings collected during one run."""

    def __init__(self, source, key_columns, other_columns, undated_key_columns=None):
        overlap = set(key_columns) & set(other_columns)
        if overlap:
            raise ValueError(f"{source}: listed both as key and non-key: {sorted(overlap)}")
        if undated_key_columns is not None and not set(undated_key_columns) <= set(key_columns):
            raise ValueError(f"{source}: undated_key must be a subset of key: "
                             f"{sorted(set(undated_key_columns) - set(key_columns))}")
        self.source = source
        self.key_columns = list(key_columns)
        self.other_columns = list(other_columns)
        self.undated_key = None if undated_key_columns is None else list(undated_key_columns)
        self.warnings = []                   # one "window: text" entry per batch that differed
        self._batch_columns = set()          # columns seen so far in the current batch
        self._batch_checked = False          # True once a non-empty page was checked

    @classmethod
    def from_config(cls, config, source):
        """Build the check for `source` from config['expected_columns'].

        Weather sources: key columns = 'time' + weather.hourly_variables (not repeated in
        expected_columns); SODA sources: the 'key' list of their entry, and the optional
        'undated_key' list for the undated backfill window.
        """
        entry = config["expected_columns"][source]
        if source in WEATHER_SOURCES:
            key = [WEATHER_TIME_COLUMN] + list(config["weather"]["hourly_variables"])
        else:
            key = entry["key"]
        return cls(source, key, entry.get("other") or [], entry.get("undated_key"))

    def undated_key_columns(self, date_column):
        """Key columns required in the undated window: undated_key from config, or every
        key column except the call date column (empty there by definition)."""
        if self.undated_key is not None:
            return list(self.undated_key)
        return [c for c in self.key_columns if c != date_column]

    def check_page(self, rows, window, key_columns=None):
        """Check one page of rows (list of dicts) before it is written.

        key_columns: the key columns required in this window (default: all of them;
        the undated window passes undated_key_columns). A page with zero rows is not
        checked.
        """
        if not rows:
            return
        columns = set()
        for row in rows:
            columns.update(row)
        self.check_columns(columns, window, key_columns)

    def check_columns(self, columns, window, key_columns=None):
        """Check a set of column names: raise SchemaError when a required key column is
        absent, else add the columns to the current batch."""
        columns = set(columns)
        required = self.key_columns if key_columns is None else key_columns
        missing = [c for c in required if c not in columns]
        if missing:
            raise SchemaError(
                f"{self.source}: key column(s) missing from every row of the fetched page "
                f"(window {window}): {', '.join(missing)}. Nothing written for this page; "
                f"manifest and watermark unchanged.")
        self._batch_columns |= columns
        self._batch_checked = True

    def finish_batch(self, window):
        """Compare the whole batch with the non-key list; log and keep a warning if it
        differs. Returns the warning text, or None. Starts a new batch."""
        columns, checked = self._batch_columns, self._batch_checked
        self._batch_columns, self._batch_checked = set(), False
        if not checked:
            return None                      # zero rows in this batch: nothing to judge
        expected = set(self.key_columns) | set(self.other_columns)
        added = sorted(columns - expected)
        missing = [c for c in self.other_columns if c not in columns]
        text = difference_text(added, missing)
        if text is None:
            return None
        log_event("schema_warning", f"{self.source}: columns differ from the expected list",
                  level="WARNING", source=self.source, window=window,
                  added=added, missing=missing)
        self.warnings.append(f"{window}: {text}")
        return text

    @property
    def warning_text(self):
        """All warnings of this run as one line for ops.run_log.schema_warnings, or None.
        Longer than WARNING_MAX_CHARS: cut, with the number of batches that differed."""
        if not self.warnings:
            return None
        text = " | ".join(self.warnings)
        if len(text) <= WARNING_MAX_CHARS:
            return text
        tail = f" ... ({len(self.warnings)} batches differ)"
        return text[:WARNING_MAX_CHARS - len(tail)] + tail


def with_schema_warnings(metrics, schema):
    """Add the run's schema warnings to the run-log metrics when there are any."""
    if schema.warning_text:
        metrics["schema_warnings"] = schema.warning_text
    return metrics


def difference_text(added, missing):
    """'added: a, b; missing in every row: c', or None when both lists are empty."""
    parts = []
    if added:
        parts.append(f"added: {', '.join(added)}")
    if missing:
        parts.append(f"missing in every row: {', '.join(missing)}")
    return "; ".join(parts) or None
