{#
  marts.outlook_department_input_days: one row per department and local day, from the first
  day of dim_time to the department's last complete day (macro outlook_window), with the
  department's demand calls of the day, its holiday from outlook_holiday_calendar and
  whether the day is an input day of mart_outlook_department_hourly.

  day_calls: demand_calls of mart_demand_hourly summed over all services and areas; days
  and hours without calls count as 0.
  Exclusion reason, the first that applies:
    clock-change day   the local day has 23 or 25 hours
    source outage day  day_calls below outlook_outage_share x the median day_calls of the
                       same weekday in the outlook_outage_reference_weeks weeks before the day
    incomplete day     at least one local hour without any demand call
  is_input_day: the day has no exclusion reason.
#}

{%- set outage_share = var('outlook_outage_share') -%}
{%- set reference_weeks = var('outlook_outage_reference_weeks') -%}

with last_day as (
    select department, window_end_date as last_complete_date
    from ({{ outlook_window() }}) w
),

department_hour as (
    select department, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2
),

day_stats as (
    select l.department, t.date_local,
           min(t.weekday_number)                                 as weekday_number,
           count(*)                                              as n_hours,
           coalesce(sum(c.calls), 0)                             as day_calls,
           count(*) filter (where coalesce(c.calls, 0) = 0)      as empty_hours
    from last_day l
    join {{ ref('dim_time') }} t on t.date_local <= l.last_complete_date
    left join department_hour c on c.department = l.department
                               and c.hour_utc = t.hour_utc
    group by 1, 2
),

outage_reference as (
    select d.department, d.date_local,
           percentile_cont(0.5) within group (order by p.day_calls) as reference_calls
    from day_stats d
    join day_stats p on p.department = d.department
                    and p.weekday_number = d.weekday_number
                    and p.date_local between d.date_local - {{ 7 * reference_weeks }}
                                         and d.date_local - 7
    group by 1, 2
),

flagged as (
    select d.*, r.reference_calls, h.holiday_name, h.holiday_group,
           case
               when d.n_hours <> 24 then 'clock-change day'
               when d.day_calls < {{ outage_share }} * r.reference_calls then 'source outage day'
               when d.empty_hours > 0 then 'incomplete day'
           end as exclusion_reason
    from day_stats d
    left join outage_reference r on r.department = d.department
                                and r.date_local = d.date_local
    left join {{ ref('outlook_holiday_calendar') }} h on h.date_local = d.date_local
)

select
    department::text                                       as department,
    date_local::date                                       as date_local,
    weekday_number::integer                                as weekday_number,
    n_hours::integer                                       as n_hours,
    day_calls::integer                                     as day_calls,
    empty_hours::integer                                   as empty_hours,
    round(reference_calls::numeric, 1)::numeric(10, 1)     as outage_reference_calls,
    holiday_name::text                                     as holiday_name,
    holiday_group::text                                    as holiday_group,
    coalesce(holiday_group, 'normal day')::text            as day_type,
    exclusion_reason::text                                 as exclusion_reason,
    (exclusion_reason is null)::boolean                    as is_input_day
from flagged
