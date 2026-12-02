-- One row per police call (cad_number), from silver.police_call (times of the first unit).
-- Links to the three dimensions, marks demand / 911 calls and linked calls,
-- and adds the two response-time durations.
--
-- Definitions (written out in schema.yml as well):
--   is_demand_call   = 911 calls (N) and 311/HSOC calls; officer-initiated (Y) is not demand
--   is_911_call      = onview_flag N; only these get response times
--   has_*            = both timestamps of the metric exist, regardless of order, every call
--   is_*_order_valid = carried from Silver: true / false / NULL (a time is missing)
--   *_s              = duration in whole seconds, rounded to the nearest second;
--                      set only for 911 calls with both timestamps present AND valid
--                      order, otherwise NULL
--   priority_final   = final priority from Silver (A, B, C, I, Other)
--   is_zero_*        = true when the duration is set and equals 0 s; never NULL

select
    cad_number::text                                           as cad_number,

    -- dimension keys
    (date_trunc('hour', received_utc at time zone 'UTC') at time zone 'UTC')::timestamptz
                                                               as hour_utc,
    area::text                                                 as area,
    'Police'::text                                             as department,
    agency::text                                               as service_source_value,

    -- call kind
    onview_flag::text                                          as onview_flag,
    (onview_flag in ('N', 'HSOC'))::boolean                    as is_demand_call,
    (onview_flag = 'N')::boolean                               as is_911_call,
    (dup_cad_number is not null)::boolean                      as is_linked_duplicate,

    -- first-unit times (UTC)
    received_utc::timestamptz                                  as received_utc,
    dispatch_utc::timestamptz                                  as dispatch_utc,
    on_scene_utc::timestamptz                                  as on_scene_utc,

    -- coverage (every call)
    (received_utc is not null and on_scene_utc is not null)::boolean   as has_call_to_arrival,
    (dispatch_utc is not null and on_scene_utc is not null)::boolean   as has_dispatch_to_arrival,

    -- validity (from Silver)
    is_call_to_arrival_order_valid::boolean                    as is_call_to_arrival_order_valid,
    is_dispatch_to_arrival_order_valid::boolean                as is_dispatch_to_arrival_order_valid,

    -- durations (911 calls only)
    case when onview_flag = 'N' and is_call_to_arrival_order_valid is true
         then round(extract(epoch from on_scene_utc - received_utc))::integer
    end                                                        as call_to_arrival_s,
    case when onview_flag = 'N' and is_dispatch_to_arrival_order_valid is true
         then round(extract(epoch from on_scene_utc - dispatch_utc))::integer
    end                                                        as dispatch_to_arrival_s,

    -- priority (from Silver: A, B, C, I or Other; never NULL there)
    priority_final::text                                       as priority_final,

    -- zero-second durations: true when the duration is set and equals 0 s
    coalesce(
      case when onview_flag = 'N' and is_call_to_arrival_order_valid is true
           then round(extract(epoch from on_scene_utc - received_utc))::integer end = 0,
      false)::boolean                                          as is_zero_call_to_arrival,
    coalesce(
      case when onview_flag = 'N' and is_dispatch_to_arrival_order_valid is true
           then round(extract(epoch from on_scene_utc - dispatch_utc))::integer end = 0,
      false)::boolean                                          as is_zero_dispatch_to_arrival

from {{ ref('police_call') }}
