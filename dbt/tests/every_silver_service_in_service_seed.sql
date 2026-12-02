-- Every fire/EMS service class and every police agency in Silver exists in the
-- service seed. Returns the missing values; passes with 0 rows.
-- A failure means a new class or agency: add it to seeds/service.csv or fix it upstream.
select 'Fire/EMS' as department, c.service_class as source_value, count(*) as calls
from {{ ref('fire_ems_call') }} c
where not exists (select 1 from {{ ref('service') }} s
                  where s.department = 'Fire/EMS' and s.source_value = c.service_class)
group by c.service_class
union all
select 'Police', c.agency, count(*)
from {{ ref('police_call') }} c
where not exists (select 1 from {{ ref('service') }} s
                  where s.department = 'Police' and s.source_value = c.agency)
group by c.agency
