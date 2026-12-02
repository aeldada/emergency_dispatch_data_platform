-- The seed weather_impact has one row per target_level + target_name + factor + class.
select target_level, target_name, factor, class, count(*) as rows_found
from {{ ref('weather_impact') }}
group by target_level, target_name, factor, class
having count(*) > 1
