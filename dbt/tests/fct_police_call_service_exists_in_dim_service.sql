-- Every fact row finds its service in dim_service (two-column key).
-- Returns unmatched rows grouped by value; passes with 0 rows.
select f.department, f.service_source_value, count(*) as calls
from {{ ref('fct_police_call') }} f
where not exists (select 1 from {{ ref('dim_service') }} s
                  where s.department = f.department
                    and s.source_value = f.service_source_value)
group by f.department, f.service_source_value
