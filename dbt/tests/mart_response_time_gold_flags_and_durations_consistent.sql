-- Gold inputs of mart_response_time, per department and metric: no call with both times
-- (has_*) but no order flag, and no call with a valid order but no duration.
-- Durations exist for police 911 calls only, so that check covers the mart's input
-- (fire/EMS all calls, police 911 calls).
select 'Fire/EMS' as department, 'c2a' as metric, 'flag missing' as problem, count(*) as n
from {{ ref('fct_fire_call') }} where has_call_to_arrival and is_call_to_arrival_order_valid is null
having count(*) > 0
union all
select 'Fire/EMS', 'd2a', 'flag missing', count(*)
from {{ ref('fct_fire_call') }} where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid is null
having count(*) > 0
union all
select 'Fire/EMS', 'c2a', 'duration missing', count(*)
from {{ ref('fct_fire_call') }} where is_call_to_arrival_order_valid is true and call_to_arrival_s is null
having count(*) > 0
union all
select 'Fire/EMS', 'd2a', 'duration missing', count(*)
from {{ ref('fct_fire_call') }} where is_dispatch_to_arrival_order_valid is true and dispatch_to_arrival_s is null
having count(*) > 0
union all
select 'Police', 'c2a', 'flag missing', count(*)
from {{ ref('fct_police_call') }} where has_call_to_arrival and is_call_to_arrival_order_valid is null
having count(*) > 0
union all
select 'Police', 'd2a', 'flag missing', count(*)
from {{ ref('fct_police_call') }} where has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid is null
having count(*) > 0
union all
select 'Police', 'c2a', 'duration missing', count(*)
from {{ ref('fct_police_call') }} where is_911_call and is_call_to_arrival_order_valid is true and call_to_arrival_s is null
having count(*) > 0
union all
select 'Police', 'd2a', 'duration missing', count(*)
from {{ ref('fct_police_call') }} where is_911_call and is_dispatch_to_arrival_order_valid is true and dispatch_to_arrival_s is null
having count(*) > 0
