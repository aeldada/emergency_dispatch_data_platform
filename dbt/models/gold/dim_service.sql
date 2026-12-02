-- One row per service: five fire/EMS service classes and four police agencies.
-- Built from the fixed seed. Facts join on department + source_value
-- (the exact Silver value); service_name is the reader-facing label.
select
    department::text   as department,
    source_value::text as source_value,
    service_name::text as service_name
from {{ ref('service') }}
