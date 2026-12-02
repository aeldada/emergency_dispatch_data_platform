-- Every area in the Silver call tables exists in the area seed.
-- Returns the missing names with their source table; passes with 0 rows.
-- A failure means a new or misspelled area: add it to seeds/area.csv or fix it upstream.
select 'fire_ems_call' as source_table, c.area, count(*) as calls
from {{ ref('fire_ems_call') }} c
where not exists (select 1 from {{ ref('area') }} s where s.area = c.area)
group by c.area
union all
select 'police_call', c.area, count(*)
from {{ ref('police_call') }} c
where not exists (select 1 from {{ ref('area') }} s where s.area = c.area)
group by c.area
