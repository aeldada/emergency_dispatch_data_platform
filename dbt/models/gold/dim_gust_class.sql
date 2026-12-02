-- One row per wind gust class (3), from the seed weather_gust_class (NWS MTR criteria).
select
    gust_class::text            as gust_class,
    lower_kmh::numeric          as lower_kmh,
    upper_kmh::numeric          as upper_kmh,
    lower_is_inclusive::boolean as lower_is_inclusive,
    upper_is_inclusive::boolean as upper_is_inclusive,
    sort_order::integer         as sort_order,
    source_note::text           as source_note
from {{ ref('weather_gust_class') }}
