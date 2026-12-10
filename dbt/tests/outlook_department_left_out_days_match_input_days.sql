-- outlook_department_left_out_days holds exactly the days of outlook_department_input_days
-- that are not input days, with the same reason and day calls. Returns the differences;
-- passes with 0 rows.
with expected as (
    select department, date_local, exclusion_reason, day_calls
    from {{ ref('outlook_department_input_days') }}
    where not is_input_day
),
actual as (
    select department, date_local, exclusion_reason, day_calls
    from {{ ref('outlook_department_left_out_days') }}
)
select 'missing in left-out days' as problem, * from (select * from expected except all select * from actual) m
union all
select 'not an excluded input day', * from (select * from actual except all select * from expected) u
