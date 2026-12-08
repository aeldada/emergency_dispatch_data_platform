"""Pipeline health: run log, dbt node results, event hours, JSON log lines, Airflow callbacks.

Every module here imports only the standard library at import time, so Airflow's own
Python (callbacks) and the project virtualenv (pipeline steps) can both use it.
"""
