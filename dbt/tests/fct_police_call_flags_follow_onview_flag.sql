-- is_demand_call and is_911_call follow onview_flag; is_linked_duplicate equals
-- "dup_cad_number is not null" in Silver (joined back on cad_number).
-- Returns broken rows; passes with 0 rows.
select f.cad_number, f.onview_flag, f.is_demand_call, f.is_911_call,
       f.is_linked_duplicate, s.dup_cad_number
from {{ ref('fct_police_call') }} f
left join {{ ref('police_call') }} s on s.cad_number = f.cad_number
where s.cad_number is null
   or f.is_demand_call      is distinct from (f.onview_flag in ('N', 'HSOC'))
   or f.is_911_call         is distinct from (f.onview_flag = 'N')
   or f.is_linked_duplicate is distinct from (s.dup_cad_number is not null)
