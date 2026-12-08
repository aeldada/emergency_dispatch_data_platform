-- Every hour and service has one effect (or none) and one reason, the same in all its
-- area rows and the Citywide row. Returns the hours and services with more than one.
select hour_utc, department, service_source_value,
       count(distinct coalesce(selected_effect_pct::text, 'none')) as n_effects,
       count(distinct selection_reason)                           as n_reasons
from {{ ref('mart_outlook_weather_adjusted') }}
group by 1, 2, 3
having count(distinct coalesce(selected_effect_pct::text, 'none')) > 1
    or count(distinct selection_reason) > 1
