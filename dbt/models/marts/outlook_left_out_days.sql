{#
  marts.outlook_left_out_days: the local days left out of the baseline outlook's window
  (mart_outlook_hourly), one row per department and day.

  Window: per department, the last outlook_window_weeks weeks up to its last complete day
  (macro outlook_window).
  Low-day rule: a day is left out when the department's total demand calls of that local
  day are below outlook_low_day_share x the median of the department's daily totals on the
  same weekday within the window. Days without any call count as 0 calls. The rule is
  meant for source outages (whole days with almost no data), so it looks at the department
  total, not at single services.
#}

{%- set share = var('outlook_low_day_share') -%}

with outlook_window as (
    {{ outlook_window() }}
),

window_days as (
    select distinct w.department, w.window_start_date, w.window_end_date, w.window_weeks,
           t.date_local
    from outlook_window w
    join {{ ref('dim_time') }} t
      on t.date_local between w.window_start_date and w.window_end_date
),

day_calls as (
    select m.department, m.date_local, sum(m.demand_calls) as calls
    from {{ ref('mart_demand_hourly') }} m
    join outlook_window w
      on w.department = m.department
     and m.date_local between w.window_start_date and w.window_end_date
    group by 1, 2
),

days as (
    select d.department, d.date_local, d.window_start_date, d.window_end_date, d.window_weeks,
           extract(isodow from d.date_local)::integer as weekday_number,
           coalesce(c.calls, 0)                       as calls
    from window_days d
    left join day_calls c
      on c.department = d.department
     and c.date_local = d.date_local
),

weekday_median as (
    select department, weekday_number,
           percentile_cont(0.5) within group (order by calls) as median_calls
    from days
    group by 1, 2
)

select
    d.department::text                                          as department,
    d.date_local::date                                          as date_local,
    d.weekday_number::integer                                   as weekday_number,
    d.calls::integer                                            as day_calls,
    m.median_calls::numeric(10, 1)                              as weekday_median_calls,
    round(100 * d.calls / nullif(m.median_calls, 0)::numeric, 1)::numeric(6, 1)
                                                                as pct_of_weekday_median,
    {{ share }}::numeric(3, 2)                                  as low_day_share,
    d.window_start_date::date                                   as window_start_date,
    d.window_end_date::date                                     as window_end_date,
    d.window_weeks::integer                                     as window_weeks
from days d
join weekday_median m
  on m.department = d.department
 and m.weekday_number = d.weekday_number
where d.calls < {{ share }} * m.median_calls
