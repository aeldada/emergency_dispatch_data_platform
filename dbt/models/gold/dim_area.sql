-- One row per neighbourhood: the 41 analysis neighbourhoods plus "Unknown".
-- Built from the fixed seed, not from the data, so the list is stable and a new
-- source value is caught by a test instead of appearing silently.
select
    area::text as area
from {{ ref('area') }}
