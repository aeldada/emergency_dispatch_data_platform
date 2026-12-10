-- Recomputes every department day from the Gold facts and dim_time, independently of
-- mart_demand_hourly, the outlook_window macro and the holiday calendar: day calls, hours,
-- hours without calls, the outage reference median, the holiday group (macro
-- outlook_holiday_group_rule) and the exclusion reason (clock-change day, source outage
-- day, incomplete day, the first that applies). Returns the days that differ; passes with 0 rows.
{%- set outage_share = var('outlook_outage_share') %}
{%- set reference_weeks = var('outlook_outage_reference_weeks') %}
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
days as (
    select l.department, t.date_local, min(t.weekday_number) as weekday_number,
           count(*) as n_hours, coalesce(sum(h.calls), 0) as day_calls,
           count(*) filter (where h.calls is null) as empty_hours
    from last_day l
    join {{ ref('dim_time') }} t on t.date_local <= l.last_complete_date
    left join hour_calls h on h.department = l.department and h.hour_utc = t.hour_utc
    group by 1, 2
),
reference as (
    select d.department, d.date_local,
           percentile_cont(0.5) within group (order by p.day_calls) as reference_calls
    from days d
    join days p on p.department = d.department
               and p.weekday_number = d.weekday_number
               and p.date_local between d.date_local - {{ 7 * reference_weeks }} and d.date_local - 7
    group by 1, 2
),
recomputed as (
    select d.department, d.date_local, d.n_hours, d.day_calls, d.empty_hours,
           round(r.reference_calls::numeric, 1) as outage_reference_calls,
           {{ outlook_holiday_group_rule('d.date_local') }} as holiday_group,
           case when d.n_hours <> 24 then 'clock-change day'
                when d.day_calls < {{ outage_share }} * r.reference_calls then 'source outage day'
                when d.empty_hours > 0 then 'incomplete day' end as exclusion_reason
    from days d
    left join reference r on r.department = d.department and r.date_local = d.date_local
)
select r.department, r.date_local,
       r.day_calls, m.day_calls as model_day_calls,
       r.exclusion_reason, m.exclusion_reason as model_exclusion_reason,
       r.holiday_group, m.holiday_group as model_holiday_group
from recomputed r
left join {{ ref('outlook_department_input_days') }} m
  on m.department = r.department and m.date_local = r.date_local
where m.department is null
   or m.day_calls <> r.day_calls
   or m.n_hours <> r.n_hours
   or m.empty_hours <> r.empty_hours
   or m.outage_reference_calls is distinct from r.outage_reference_calls
   or m.holiday_group is distinct from r.holiday_group
   or m.exclusion_reason is distinct from r.exclusion_reason
   or m.is_input_day <> (r.exclusion_reason is null)
