{#
  marts.mart_outlook_department_hourly: expected demand calls per department and hour for
  the outlook_horizon_days local days after the department's last complete day (macro
  outlook_window), one row per real UTC hour (23 or 25 hours on a clock-change day).

  expected_calls = level x weekday factor x holiday factor x hourly share, with the parts
  computed from the input days of outlook_department_input_days up to and including the
  last complete day. Level, weekday factor and hourly share use only the input days in no
  holiday group (normal days):
    level           mean day_calls of the normal days in the outlook_level_weeks weeks
                    ending at the last complete day
    weekday factor  over the outlook_shape_weeks weeks ending at the last complete day:
                    mean day_calls of the weekday's normal days / mean day_calls of all
                    normal days, divided by the mean of the 7 ratios
    hourly share    over the same weeks and normal days, per weekday: demand calls in the
                    local hour of day /
                    demand calls of that weekday (the 24 shares of a weekday sum to 1); an
                    hour gets the share of its local hour of day, so a repeated local hour
                    gets it twice and a skipped local hour has no row
    holiday factor  per holiday group of outlook_holiday_calendar: mean over the group's
                    input days whose last reference day is on or before the last complete
                    day of (day_calls / mean day_calls of its reference days); reference days
                    = input days in no holiday group on the same weekday up to
                    outlook_holiday_reference_weeks weeks before and after; days with fewer
                    than outlook_holiday_min_reference_days reference days are not used.
                    1 on days in no holiday group.
  legacy_52_week_hour_of_week_mean_calls: the hour-of-week value of mart_outlook_hourly for
  the department, summed over its services (Citywide rows); for comparison only. Null when
  mart_outlook_hourly has no row for that hour of week.

  Weather adjustment (experimental, see mart_outlook_accuracy_kpi.adjusted_label):
  forecast = one single download for the whole outlook, the latest in
  fct_weather_forecast_hour. The department effect for the hour's rain and gust class comes
  from weather_effect_department_selection and is applied only when the hour is in that
  download and the lead time, from the download's local date to the hour's local date, is at
  most var outlook_weather_max_lead_days; otherwise the hour stays at baseline.
    adjusted_expected_calls = expected_calls x (1 + weather_effect_pct / 100)
  expected_calls stays the baseline. Police has no measured department effect, so its
  adjusted value always equals the baseline.
  Limitation: heavy rain is not adjusted (the Fire/EMS rain effect was measured for
  moderate rain only and does not include higher classes).
#}

{%- set tz = var('source_timezone') -%}
{%- set horizon = var('outlook_horizon_days') -%}
{%- set level_weeks = var('outlook_level_weeks') -%}
{%- set shape_weeks = var('outlook_shape_weeks') -%}
{%- set reference_weeks = var('outlook_holiday_reference_weeks') -%}
{%- set min_reference_days = var('outlook_holiday_min_reference_days') -%}
{%- set max_lead = var('outlook_weather_max_lead_days') -%}

with last_day as (
    select department, window_end_date as last_complete_date
    from ({{ outlook_window() }}) w
),

input_days as (
    select department, date_local, weekday_number, day_calls::numeric as day_calls,
           holiday_group
    from {{ ref('outlook_department_input_days') }}
    where is_input_day
),

department_hour as (
    select department, hour_utc, sum(demand_calls) as calls
    from {{ ref('mart_demand_hourly') }}
    group by 1, 2
),

normal_days as (
    select * from input_days where holiday_group is null
),

level as (
    select l.department, avg(d.day_calls) as level_calls, count(*) as n_days
    from last_day l
    join normal_days d on d.department = l.department
                     and d.date_local between l.last_complete_date - {{ 7 * level_weeks - 1 }}
                                          and l.last_complete_date
    group by 1
),

shape_days as (
    select d.*
    from last_day l
    join normal_days d on d.department = l.department
                     and d.date_local between l.last_complete_date - {{ 7 * shape_weeks - 1 }}
                                          and l.last_complete_date
),

weekday_ratio as (
    select w.department, w.weekday_number, w.weekday_mean / a.day_mean as ratio, a.n_days
    from (
        select department, weekday_number, avg(day_calls) as weekday_mean
        from shape_days group by 1, 2
    ) w
    join (
        select department, avg(day_calls) as day_mean, count(*) as n_days
        from shape_days group by 1
    ) a on a.department = w.department
),

weekday_factor as (
    select department, weekday_number, n_days,
           ratio / avg(ratio) over (partition by department) as factor
    from weekday_ratio
),

shape_day_hour as (
    -- input days have 24 local hours, one per hour of day
    select d.department, d.weekday_number, t.hour_of_day, coalesce(c.calls, 0) as calls
    from shape_days d
    join {{ ref('dim_time') }} t on t.date_local = d.date_local
    left join department_hour c on c.department = d.department
                               and c.hour_utc = t.hour_utc
),

hourly_share as (
    select department, weekday_number, hour_of_day,
           sum(calls)::numeric
             / sum(sum(calls)) over (partition by department, weekday_number) as share
    from shape_day_hour
    group by 1, 2, 3
),

holiday_reference as (
    select h.department, h.date_local, h.holiday_group, h.day_calls,
           count(r.date_local)  as n_reference_days,
           avg(r.day_calls)     as reference_calls
    from input_days h
    left join input_days r on r.department = h.department
                          and r.weekday_number = h.weekday_number
                          and r.holiday_group is null
                          and r.date_local between h.date_local - {{ 7 * reference_weeks }}
                                               and h.date_local + {{ 7 * reference_weeks }}
                          and r.date_local <> h.date_local
    where h.holiday_group is not null
    group by 1, 2, 3, 4
),

holiday_factor as (
    select l.department, h.holiday_group,
           avg(h.day_calls / h.reference_calls) as factor,
           count(*)                             as n_occurrences
    from last_day l
    join holiday_reference h on h.department = l.department
                            and h.date_local + {{ 7 * reference_weeks }} <= l.last_complete_date
    where h.n_reference_days >= {{ min_reference_days }}
    group by 1, 2
),

legacy_slot as (
    select department, hour_of_week, sum(expected_calls) as expected_calls
    from (
        select department, service_source_value, hour_of_week,
               avg(expected_calls) as expected_calls
        from {{ ref('mart_outlook_hourly') }}
        where area = 'Citywide'
        group by 1, 2, 3
    ) s
    group by 1, 2
),

outlook_hours as (
    select l.department, l.last_complete_date, t.hour_utc, t.hour_local, t.date_local,
           t.hour_of_day, t.hour_of_week, t.weekday_number
    from last_day l
    join {{ ref('dim_time') }} t
      on t.date_local between l.last_complete_date + 1 and l.last_complete_date + {{ horizon }}
),

latest_download as (
    select max(fetched_at_utc) as fetched_at_utc
    from {{ ref('fct_weather_forecast_hour') }}
),

forecast as (
    select f.hour_utc, f.rain_class, f.gust_class
    from {{ ref('fct_weather_forecast_hour') }} f
    join latest_download l on l.fetched_at_utc = f.fetched_at_utc
),

hour_weather as (
    select
        o.department,
        o.hour_utc,
        l.fetched_at_utc                                              as forecast_fetched_at_utc,
        (o.date_local - (l.fetched_at_utc at time zone '{{ tz }}')::date)
                                                                      as forecast_lead_days,
        f.rain_class,
        f.gust_class,
        f.hour_utc is not null                                        as is_in_forecast,
        f.hour_utc is not null
          and (o.date_local - (l.fetched_at_utc at time zone '{{ tz }}')::date) <= {{ max_lead }}
                                                                      as is_within_lead
    from outlook_hours o
    cross join latest_download l
    left join forecast f on f.hour_utc = o.hour_utc
),

hour_effect as (
    select
        w.*,
        s.selected_effect_pct,
        s.effect_factor,
        case
            when not w.is_in_forecast then 'not in forecast'
            when not w.is_within_lead then 'beyond {{ max_lead }}-day forecast lead'
            else s.selection_reason
        end                                                           as selection_reason
    from hour_weather w
    left join {{ ref('weather_effect_department_selection') }} s
      on s.department = w.department
     and s.rain_class = w.rain_class
     and s.gust_class = w.gust_class
     and w.is_within_lead
)

select
    o.hour_utc::timestamptz                                            as hour_utc,
    o.hour_local::timestamp                                            as hour_local,
    o.date_local::date                                                 as date_local,
    o.hour_of_day::integer                                             as hour_of_day,
    o.hour_of_week::integer                                            as hour_of_week,
    o.weekday_number::integer                                          as weekday_number,
    (o.date_local - o.last_complete_date)::integer                     as forecast_day_number,
    o.department::text                                                 as department,
    cal.holiday_name::text                                             as holiday_name,
    cal.holiday_group::text                                            as holiday_group,
    (lv.level_calls * wf.factor
       * case when cal.holiday_group is null then 1 else hf.factor end
       * hs.share)::numeric                                            as expected_calls,
    (lv.level_calls * wf.factor
       * case when cal.holiday_group is null then 1 else hf.factor end)::numeric
                                                                       as expected_day_calls,
    lv.level_calls::numeric                                            as level_calls_per_day,
    wf.factor::numeric                                                 as weekday_factor,
    (case when cal.holiday_group is null then 1 else hf.factor end)::numeric
                                                                       as holiday_factor,
    hf.n_occurrences::integer                                          as holiday_occurrences_used,
    hs.share::numeric                                                  as hourly_share,
    ls.expected_calls::numeric                                         as legacy_52_week_hour_of_week_mean_calls,
    o.last_complete_date::date                                         as last_complete_date,
    (o.last_complete_date - {{ 7 * level_weeks - 1 }})::date           as level_start_date,
    {{ level_weeks }}::integer                                         as level_weeks,
    lv.n_days::integer                                                 as level_input_days,
    (o.last_complete_date - {{ 7 * shape_weeks - 1 }})::date           as shape_start_date,
    {{ shape_weeks }}::integer                                         as shape_weeks,
    wf.n_days::integer                                                 as shape_input_days,
    ((now() at time zone '{{ tz }}')::date)::date                      as as_of_date,
    we.forecast_fetched_at_utc::timestamptz                            as forecast_fetched_at_utc,
    we.forecast_lead_days::integer                                     as forecast_lead_days,
    we.rain_class::text                                                as rain_class,
    we.gust_class::text                                                as gust_class,
    we.selected_effect_pct::numeric                                    as weather_effect_pct,
    we.effect_factor::text                                             as weather_effect_factor,
    we.selection_reason::text                                          as weather_selection_reason,
    (case when we.selected_effect_pct is null then 'baseline' else 'adjusted' end)::text
                                                                       as weather_value_type,
    (lv.level_calls * wf.factor
       * case when cal.holiday_group is null then 1 else hf.factor end
       * hs.share
       * case when we.selected_effect_pct is null then 1
              else 1 + we.selected_effect_pct / 100 end)::numeric        as adjusted_expected_calls
from outlook_hours o
left join {{ ref('outlook_holiday_calendar') }} cal on cal.date_local = o.date_local
left join level lv on lv.department = o.department
left join weekday_factor wf on wf.department = o.department
                           and wf.weekday_number = o.weekday_number
left join hourly_share hs on hs.department = o.department
                         and hs.weekday_number = o.weekday_number
                         and hs.hour_of_day = o.hour_of_day
left join holiday_factor hf on hf.department = o.department
                           and hf.holiday_group = cal.holiday_group
left join legacy_slot ls on ls.department = o.department
                        and ls.hour_of_week = o.hour_of_week
left join hour_effect we on we.department = o.department
                        and we.hour_utc = o.hour_utc
