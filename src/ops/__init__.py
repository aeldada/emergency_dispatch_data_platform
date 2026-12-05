"""Pipeline health (Stage 11): run log, JSON log lines, Airflow callbacks, dbt results.

Every module here imports only the standard library at import time, so Airflow's own
Python (callbacks) and the project virtualenv (pipeline steps) can both use it.
"""
