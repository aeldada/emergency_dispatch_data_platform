-- Checks what dashboard_reader can and cannot do. Run with psql as dashboard_reader.
-- Prints one PASS or FAIL line per check, then the number of failed checks.
--
-- Everything runs in one read-write transaction that is rolled back at the end, so a check
-- that wrongly succeeds leaves nothing behind. Read-write is switched on to show that writes
-- are refused by missing rights, not only by the role's read-only default.

begin transaction read write;

do $$
declare
    check_row   record;
    row_count   bigint;
    worked      boolean;
    message     text;
    failures    integer := 0;
begin
    for check_row in
        select * from (values
            ('reads marts.mart_demand_hourly',        'select count(*) from marts.mart_demand_hourly',        true),
            ('reads marts.mart_outlook_hourly',       'select count(*) from marts.mart_outlook_hourly',       true),
            ('reads marts.mart_response_time',        'select count(*) from marts.mart_response_time',        true),
            ('reads marts.mart_weather_impact',       'select count(*) from marts.mart_weather_impact',       true),
            ('reads marts.weather_effect_comparison', 'select count(*) from marts.weather_effect_comparison', true),
            ('reads marts.weather_effect_department_selection', 'select count(*) from marts.weather_effect_department_selection', true),
            ('reads ops.pipeline_health',             'select count(*) from ops.pipeline_health',             true),
            ('reads ops.run_log',                     'select count(*) from ops.run_log',                     true),
            ('reads ops.pipeline_status',             'select count(*) from ops.pipeline_status',             true),
            ('reads ops.pipeline_run_status',         'select count(*) from ops.pipeline_run_status',         true),
            ('reads ops.pipeline_run_row_count',      'select count(*) from ops.pipeline_run_row_count',      true),
            ('reads ops.dbt_node_result',             'select count(*) from ops.dbt_node_result',             true),
            ('reads marts.mart_outlook_accuracy_kpi', 'select count(*) from marts.mart_outlook_accuracy_kpi', true),
            ('reads marts.mart_outlook_department_hourly', 'select count(*) from marts.mart_outlook_department_hourly', true),
            ('cannot read bronze.loaded_files',       'select count(*) from bronze.loaded_files',             false),
            ('cannot read silver.fire_ems_call',      'select count(*) from silver.fire_ems_call',            false),
            ('cannot read gold.fct_fire_call',        'select count(*) from gold.fct_fire_call',              false),
            ('cannot read quarantine.fire_ems_quarantine', 'select count(*) from quarantine.fire_ems_quarantine', false),
            ('cannot insert into a mart',   'insert into marts.mart_weather_impact select * from marts.mart_weather_impact where false', false),
            ('cannot update a mart',        'update marts.mart_weather_impact set class = class where false', false),
            ('cannot delete from a mart',   'delete from marts.mart_weather_impact where false',              false),
            ('cannot truncate a mart',      'truncate marts.mart_weather_impact',                             false),
            ('cannot drop a mart',          'drop table marts.mart_weather_impact',                           false),
            ('cannot insert into ops.run_log', 'insert into ops.run_log select * from ops.run_log where false', false),
            ('cannot create a table in marts',  'create table marts.reader_check (i integer)',  false),
            ('cannot create a table in ops',    'create table ops.reader_check (i integer)',    false),
            ('cannot create a table in public', 'create table public.reader_check (i integer)', false),
            ('cannot create a temporary table', 'create temporary table reader_check (i integer)', false),
            ('cannot create a schema',          'create schema reader_check',                   false)
        ) as checks(name, statement, should_work)
    loop
        row_count := null;
        message := null;
        begin
            if check_row.statement like 'select count(*)%' then
                execute check_row.statement into row_count;
            else
                execute check_row.statement;
            end if;
            worked := true;
        exception when others then
            worked := false;
            message := sqlerrm;
        end;

        if worked = check_row.should_work then
            raise notice 'PASS  %  %', check_row.name,
                coalesce(row_count::text || ' rows', message, 'refused');
        else
            failures := failures + 1;
            raise notice 'FAIL  %  %', check_row.name,
                coalesce(row_count::text || ' rows', message, 'statement was allowed');
        end if;
    end loop;

    raise notice '% check(s) failed', failures;
end
$$;

rollback;
