-- Recomputes the whole department outlook from the Gold facts and dim_time, independently
-- of mart_demand_hourly, the outlook_window macro, outlook_department_input_days and the
-- holiday calendar (holiday groups by macro outlook_holiday_group_rule):
--   last complete day  the day before the department's newest local day with a demand call
--   input days         days up to the last complete day with 24 hours, no hour without a
--                      demand call, and day calls not below outlook_outage_share x the
--                      median of the same weekday in the outlook_outage_reference_weeks
--                      weeks before
--   normal days        input days in no holiday group; level, weekday factor and hourly
--                      share use only these
--   level, weekday factor, hourly share, holiday factor  as described in
--                      mart_outlook_department_hourly
-- Every outlook hour must match the mart's expected_calls within the decimal tolerance,
-- and both sides must have the same hours. Returns the differences; passes with 0 rows.
{%- set horizon = var('outlook_horizon_days') %}
{%- set level_weeks = var('outlook_level_weeks') %}
{%- set shape_weeks = var('outlook_shape_weeks') %}
{%- set holiday_weeks = var('outlook_holiday_reference_weeks') %}
{%- set min_reference_days = var('outlook_holiday_min_reference_days') %}
{%- set outage_share = var('outlook_outage_share') %}
{%- set outage_weeks = var('outlook_outage_reference_weeks') %}
with calls as (
    select department, hour_utc from {{ ref('fct_fire_call') }}
    union all
    select department, hour_utc from {{ ref('fct_police_call') }}
    where is_demand_call
),
hour_calls as (
    select department, hour_utc, count(*) as calls from calls group by 1, 2
),
last_day as (
    select c.department, max(t.date_local) - 1 as last_complete_date
    from hour_calls c
    join {{ ref('dim_time') }} t on t.hour_utc = c.hour_utc
    group by 1
),
day_hour as (
    select l.department, t.date_local, t.weekday_number, t.hour_of_day,
           coalesce(h.calls, 0) as calls
    from last_day l
    join {{ ref('dim_time') }} t on t.date_local <= l.last_complete_date
    left join hour_calls h on h.department = l.department and h.hour_utc = t.hour_utc
),
days as (
    select department, date_local, min(weekday_number) as weekday_number, count(*) as n_hours,
           sum(calls) as day_calls, count(*) filter (where calls = 0) as empty_hours
    from day_hour
    group by 1, 2
),
outage_reference as (
    select d.department, d.date_local,
           percentile_cont(0.5) within group (order by p.day_calls) as reference_calls
    from days d
    join days p on p.department = d.department
               and p.weekday_number = d.weekday_number
               and p.date_local between d.date_local - {{ 7 * outage_weeks }} and d.date_local - 7
    group by 1, 2
),
input_days as (
    select d.department, d.date_local, d.weekday_number, d.day_calls,
           {{ outlook_holiday_group_rule('d.date_local') }} as holiday_group
    from days d
    left join outage_reference r on r.department = d.department and r.date_local = d.date_local
    where d.n_hours = 24
      and d.empty_hours = 0
      and not coalesce(d.day_calls < {{ outage_share }} * r.reference_calls, false)
),
level as (
    select l.department, sum(d.day_calls) / count(*) as level_calls
    from last_day l
    join input_days d on d.department = l.department
                     and d.holiday_group is null
                     and d.date_local > l.last_complete_date - {{ 7 * level_weeks }}
                     and d.date_local <= l.last_complete_date
    group by 1
),
shape_days as (
    select d.*
    from last_day l
    join input_days d on d.department = l.department
                     and d.holiday_group is null
                     and d.date_local > l.last_complete_date - {{ 7 * shape_weeks }}
                     and d.date_local <= l.last_complete_date
),
weekday_ratio as (
    select w.department, w.weekday_number,
           (w.calls / w.n) / (a.calls / a.n) as ratio
    from (select department, weekday_number, sum(day_calls) as calls, count(*) as n
          from shape_days group by 1, 2) w
    join (select department, sum(day_calls) as calls, count(*) as n
          from shape_days group by 1) a on a.department = w.department
),
weekday_factor as (
    select r.department, r.weekday_number, r.ratio / m.mean_ratio as factor
    from weekday_ratio r
    join (select department, sum(ratio) / count(*) as mean_ratio
          from weekday_ratio group by 1) m on m.department = r.department
),
hourly_share as (
    select h.department, h.weekday_number, h.hour_of_day,
           sum(h.calls)::numeric / max(t.calls) as share
    from day_hour h
    join shape_days s on s.department = h.department and s.date_local = h.date_local
    join (select department, weekday_number, sum(day_calls) as calls
          from shape_days group by 1, 2) t
      on t.department = h.department and t.weekday_number = h.weekday_number
    group by 1, 2, 3
),
holiday_occurrence as (
    select h.department, h.date_local, h.holiday_group,
           h.day_calls / (sum(r.day_calls) / count(*)) as ratio,
           count(*) as n_reference_days
    from input_days h
    join input_days r on r.department = h.department
                     and r.holiday_group is null
                     and r.date_local in (h.date_local - 7 * {{ holiday_weeks }},
                                          {%- for k in range(1, holiday_weeks) %} h.date_local - {{ 7 * k }}, h.date_local + {{ 7 * k }},{% endfor %}
                                          h.date_local + 7 * {{ holiday_weeks }})
    where h.holiday_group is not null
    group by 1, 2, 3, h.day_calls
),
holiday_factor as (
    select l.department, o.holiday_group, sum(o.ratio) / count(*) as factor
    from last_day l
    join holiday_occurrence o on o.department = l.department
                             and o.date_local + {{ 7 * holiday_weeks }} <= l.last_complete_date
    where o.n_reference_days >= {{ min_reference_days }}
    group by 1, 2
),
recomputed as (
    select l.department, t.hour_utc,
           lv.level_calls * wf.factor
             * coalesce(hf.factor, case when {{ outlook_holiday_group_rule('t.date_local') }} is null
                                        then 1 end)
             * hs.share as expected_calls
    from last_day l
    join {{ ref('dim_time') }} t
      on t.date_local between l.last_complete_date + 1 and l.last_complete_date + {{ horizon }}
    join level lv on lv.department = l.department
    join weekday_factor wf on wf.department = l.department and wf.weekday_number = t.weekday_number
    join hourly_share hs on hs.department = l.department
                        and hs.weekday_number = t.weekday_number
                        and hs.hour_of_day = t.hour_of_day
    left join holiday_factor hf on hf.department = l.department
                               and hf.holiday_group = {{ outlook_holiday_group_rule('t.date_local') }}
)
select coalesce(r.department, m.department) as department,
       coalesce(r.hour_utc, m.hour_utc)     as hour_utc,
       r.expected_calls                     as recomputed_expected_calls,
       m.expected_calls                     as mart_expected_calls
from recomputed r
full outer join {{ ref('mart_outlook_department_hourly') }} m
  on m.department = r.department and m.hour_utc = r.hour_utc
where r.department is null or m.department is null
   or r.expected_calls is null
   or abs(r.expected_calls - m.expected_calls) > {{ var('decimal_comparison_tolerance') }}
