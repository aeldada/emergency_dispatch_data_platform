-- Every call's priority in the fact equals the Silver value. Returns broken rows.
select f.cad_number
from {{ ref('fct_police_call') }} f
join {{ ref('police_call') }} s on s.cad_number = f.cad_number
where f.priority_final is distinct from s.priority_final
