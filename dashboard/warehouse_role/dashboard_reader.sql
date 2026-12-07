-- Read-only login role for Metabase: SELECT on the marts and ops schemas only, no temporary
-- tables.
--
-- Run with psql as the role that owns the dbt models (PG_USER in .env), with the password
-- in the psql variable reader_password (a "\set reader_password '...'" line sent before
-- this file, as in the README). Stops with an error when the variable is missing.
-- Safe to run again: it creates the role only when missing and then sets everything again.
--
-- dbt drops and recreates its tables and views on every run, which removes grants made on
-- the objects themselves. The default privileges below give SELECT on every new table or
-- view that the running role creates in marts and ops, so access survives each rebuild.

\set ON_ERROR_STOP on
\if :{?reader_password}
\else
  do $$ begin raise exception 'psql variable reader_password is not set'; end $$;
\endif

select 'create role dashboard_reader'
where not exists (select 1 from pg_roles where rolname = 'dashboard_reader')
\gexec

alter role dashboard_reader with
    login nosuperuser nocreatedb nocreaterole noinherit noreplication nobypassrls
    connection limit 5
    password :'reader_password';

-- every session of the role is read-only and stops long queries
alter role dashboard_reader set default_transaction_read_only = on;
alter role dashboard_reader set statement_timeout = '60s';

select format('grant connect on database %I to dashboard_reader', current_database())
\gexec

-- no temporary tables: PUBLIC has this right by default, so it is taken from PUBLIC
select format('revoke temporary on database %I from public', current_database())
\gexec
select format('revoke temporary on database %I from dashboard_reader', current_database())
\gexec

grant usage on schema marts, ops to dashboard_reader;
grant select on all tables in schema marts, ops to dashboard_reader;

alter default privileges in schema marts, ops grant select on tables to dashboard_reader;

-- show the result
select rolname, rolcanlogin, rolsuper, rolconnlimit, rolconfig
from pg_roles where rolname = 'dashboard_reader';

select datname, datacl from pg_database where datname = current_database();

select pg_get_userbyid(defaclrole) as for_role, defaclnamespace::regnamespace as in_schema,
       defaclobjtype as object_type, defaclacl as grants
from pg_default_acl
where defaclacl::text like '%dashboard_reader%';
