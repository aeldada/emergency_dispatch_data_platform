# Airflow image for the dispatch pipeline.
# Airflow's own Python stays as delivered. The project's code and dbt run from a separate
# virtualenv (/opt/project-venv) with the repo's pinned requirements, so the two sets of
# packages never mix. The build fails if either environment has a dependency conflict.
#
# Build context: the repo root (see airflow/docker-compose.yml).
FROM apache/airflow:3.0.4

COPY requirements.txt requirements-dbt.txt /tmp/project-requirements/

USER root
RUN python -m venv /opt/project-venv \
 && chown -R airflow:0 /opt/project-venv
USER airflow

RUN /opt/project-venv/bin/pip install --no-cache-dir --upgrade pip \
 && /opt/project-venv/bin/pip install --no-cache-dir \
        -r /tmp/project-requirements/requirements.txt \
        -r /tmp/project-requirements/requirements-dbt.txt

# Fail the build on any dependency conflict, in both environments.
RUN echo "pip check: Airflow environment" && python -m pip check \
 && echo "pip check: project virtualenv" && /opt/project-venv/bin/python -m pip check
