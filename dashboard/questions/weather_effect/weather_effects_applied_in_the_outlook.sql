-- The weather effects the department outlook applies, one row per applied department effect:
-- the effect, with its sign, that marts.weather_effect_department_selection selects for some
-- combination of rain class and gust class of the selected department (the table
-- marts.mart_outlook_department_hourly joins). Only department effects apply; service and
-- call-type effects never do. Rain rows first, then wind gust rows; "or stronger" when the
-- effect also applies to higher classes. When the department has no applied effect, one row
-- with value 0 says so.
with applied as (
    select distinct
        case s.effect_factor when 'rain' then 'Rain' else 'Wind gusts' end
            || ' · ' || s.department || ', ' || s.effect_class
            || case when i.includes_higher_classes then ' or stronger' else '' end as applies_to,
        case s.effect_factor when 'rain' then 'Rain' else 'Wind gusts' end      as weather,
        case s.effect_factor when 'rain' then 1 else 2 end                      as weather_order,
        s.selected_effect_pct                                                   as effect_pct
    from marts.weather_effect_department_selection s
    join marts.mart_weather_impact i
      on i.target_level = 'department'
     and i.target_name = s.department
     and i.factor = s.effect_factor
     and i.class = s.effect_class
    where s.department = {{department}}
      and s.selected_effect_pct is not null
)
select applies_to, weather, weather_order, effect_pct
from applied
union all
select
    {{department}} || ' · no stable weather effect measured',
    'No measured effect',
    3,
    0
where not exists (select 1 from applied)
order by weather_order, effect_pct desc
