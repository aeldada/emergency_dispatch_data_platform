-- One row per fire/EMS call (call_number), from silver.fire_ems_call (first unit).
-- Links to the three dimensions and adds the two response-time durations.
--
-- Definitions (written out in schema.yml as well):
--   has_*            = both timestamps of the metric exist, regardless of order (coverage)
--   is_*_order_valid = carried from Silver: true / false / NULL (a time is missing)
--   *_s              = duration in whole seconds, rounded to the nearest second;
--                      set only when both timestamps exist AND the order is valid,
--                      otherwise NULL
--   is_zero_*        = true when the duration is set and equals 0 s; never NULL

select
    call_number::text                                          as call_number,

    -- dimension keys
    (date_trunc('hour', received_utc at time zone 'UTC') at time zone 'UTC')::timestamptz
                                                               as hour_utc,
    area::text                                                 as area,
    'Fire/EMS'::text                                           as department,
    service_class::text                                        as service_source_value,

    -- first-unit times (UTC)
    received_utc::timestamptz                                  as received_utc,
    dispatch_utc::timestamptz                                  as dispatch_utc,
    on_scene_utc::timestamptz                                  as on_scene_utc,

    -- coverage
    (received_utc is not null and on_scene_utc is not null)::boolean   as has_call_to_arrival,
    (dispatch_utc is not null and on_scene_utc is not null)::boolean   as has_dispatch_to_arrival,

    -- validity (from Silver)
    is_call_to_arrival_order_valid::boolean                    as is_call_to_arrival_order_valid,
    is_dispatch_to_arrival_order_valid::boolean                as is_dispatch_to_arrival_order_valid,

    -- durations
    case when is_call_to_arrival_order_valid is true
         then round(extract(epoch from on_scene_utc - received_utc))::integer
    end                                                        as call_to_arrival_s,
    case when is_dispatch_to_arrival_order_valid is true
         then round(extract(epoch from on_scene_utc - dispatch_utc))::integer
    end                                                        as dispatch_to_arrival_s,

    is_private_unit::boolean                                   as is_private_unit,

    -- zero-second durations: true when the duration is set and equals 0 s
    coalesce(
      case when is_call_to_arrival_order_valid is true
           then round(extract(epoch from on_scene_utc - received_utc))::integer end = 0,
      false)::boolean                                          as is_zero_call_to_arrival,
    coalesce(
      case when is_dispatch_to_arrival_order_valid is true
           then round(extract(epoch from on_scene_utc - dispatch_utc))::integer end = 0,
      false)::boolean                                          as is_zero_dispatch_to_arrival

from {{ ref('fire_ems_call') }}
