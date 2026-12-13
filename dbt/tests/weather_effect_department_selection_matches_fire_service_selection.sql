-- The Fire service has no service-level weather effect, so its effect in
-- weather_effect_selection is the Fire/EMS department effect. The department selection must
-- give the same effect and factor for every rain and gust class (both models use the shared
-- rules of weather_effect_rules.sql). Passes with 0 rows.
select d.rain_class, d.gust_class,
       d.selected_effect_pct as department_effect_pct, s.selected_effect_pct as fire_effect_pct,
       d.effect_factor as department_factor, s.effect_factor as fire_factor
from {{ ref('weather_effect_department_selection') }} d
join {{ ref('weather_effect_selection') }} s
  on s.department = d.department
 and s.service_name = 'Fire'
 and s.rain_class = d.rain_class
 and s.gust_class = d.gust_class
where d.department = 'Fire/EMS'
  and (d.selected_effect_pct is distinct from s.selected_effect_pct
       or d.effect_factor is distinct from s.effect_factor)
union all
-- the test must compare something: no Fire rows at all is a failure
select null, null, null, null, 'no Fire rows in weather_effect_selection', null
where not exists (select 1 from {{ ref('weather_effect_selection') }} where service_name = 'Fire')
