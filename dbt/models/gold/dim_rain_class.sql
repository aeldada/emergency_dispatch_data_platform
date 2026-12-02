-- One row per rain intensity class (5), from the seed weather_rain_class.
-- Bounds with their own inclusive flags reproduce p20_rerun.py's operators (D2).
select
    rain_class::text            as rain_class,
    lower_mm::numeric           as lower_mm,
    upper_mm::numeric           as upper_mm,
    lower_is_inclusive::boolean as lower_is_inclusive,
    upper_is_inclusive::boolean as upper_is_inclusive,
    sort_order::integer         as sort_order,
    source_note::text           as source_note
from {{ ref('weather_rain_class') }}
