-- has_* flags equal "both times exist" (every call). Each duration is set exactly
-- when the call is a 911 call, both times exist and the order is valid; it equals
-- the rounded time difference, is never negative, and is NULL on every Y and HSOC row.
-- Returns broken rows; passes with 0 rows.
-- is_zero_* = the duration is set and equals 0
select cad_number, 'call_to_arrival' as metric
from {{ ref('fct_police_call') }}
where has_call_to_arrival is distinct from (received_utc is not null and on_scene_utc is not null)
   or (call_to_arrival_s is not null) is distinct from
      (is_911_call and has_call_to_arrival and is_call_to_arrival_order_valid is true)
   or call_to_arrival_s <> round(extract(epoch from on_scene_utc - received_utc))
   or call_to_arrival_s < 0
   or (not is_911_call and call_to_arrival_s is not null)
   or is_zero_call_to_arrival is distinct from coalesce(call_to_arrival_s = 0, false)
union all
select cad_number, 'dispatch_to_arrival'
from {{ ref('fct_police_call') }}
where has_dispatch_to_arrival is distinct from (dispatch_utc is not null and on_scene_utc is not null)
   or (dispatch_to_arrival_s is not null) is distinct from
      (is_911_call and has_dispatch_to_arrival and is_dispatch_to_arrival_order_valid is true)
   or dispatch_to_arrival_s <> round(extract(epoch from on_scene_utc - dispatch_utc))
   or dispatch_to_arrival_s < 0
   or (not is_911_call and dispatch_to_arrival_s is not null)
   or is_zero_dispatch_to_arrival is distinct from coalesce(dispatch_to_arrival_s = 0, false)
