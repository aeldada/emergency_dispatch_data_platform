-- At every level, each metric's counts, median and p90 equal a recount of the facts
-- after removing the calls whose own timestamps of that metric are in the wrong order
-- (on scene before received for c2a, on scene before dispatch for d2a; fire/EMS: first
-- dispatched unit). Durations are recomputed from the timestamps, not taken from the
-- order flags. Also: every combination the recount finds has a mart row.
{% set tz = var('source_timezone') %}
{% set metrics = [('c2a', 'received_utc'), ('d2a', 'dispatch_utc')] %}
with calls as (
    select department, area, service_source_value as service, null::text as priority,
           received_utc, dispatch_utc, on_scene_utc
    from {{ ref('fct_fire_call') }}
    union all
    select department, area, 'All'::text, priority_final,
           received_utc, dispatch_utc, on_scene_utc
    from {{ ref('fct_police_call') }}
    where onview_flag = 'N'
),
by_period as (
    select c.*, p.period_type, p.period_start
    from calls c
    cross join lateral (values ('month'::text, date_trunc('month', c.received_utc at time zone '{{ tz }}')::date),
                               ('year'::text,  date_trunc('year',  c.received_utc at time zone '{{ tz }}')::date)) p(period_type, period_start)
),
{% for m, start in metrics %}
{{ m }}_calls as (
    select department, area, service, priority, period_type, period_start,
           case when {{ start }} is not null and on_scene_utc is not null
                then round(extract(epoch from on_scene_utc - {{ start }})) end as duration_s
    from by_period
    where not coalesce(on_scene_utc < {{ start }}, false)
),
{% for dept, split in [('Fire/EMS', 'service'), ('Police', 'priority')] %}
{{ m }}_{{ split }} as (
    select department, period_type, period_start,
           case when grouping(area) = 1 then 'Citywide' else area end as area,
           {% if split == 'service' %}
           case when grouping(service) = 1 then 'All' else service end as service,
           '-'::text as priority,
           {% else %}
           'All'::text as service,
           case when grouping(priority) = 1 then 'All' else priority end as priority,
           {% endif %}
           count(*) as n_total,
           count(duration_s) as n_both,
           count(*) filter (where duration_s = 0) as n_zero,
           count(*) filter (where duration_s > 0) as n_used,
           round(percentile_cont(0.5) within group (order by duration_s) filter (where duration_s > 0)::numeric, 1) as median_s,
           round(percentile_cont(0.9) within group (order by duration_s) filter (where duration_s > 0)::numeric, 1) as p90_s
    from {{ m }}_calls
    where department = '{{ dept }}'
    group by department, period_type, period_start,
        grouping sets ((area, {{ split }}), (area), ({{ split }}), ())
    {% if split == 'priority' %}
    having not (grouping(priority) = 0 and priority in ('Other', 'I'))
    {% endif %}
),
{% endfor %}
{{ m }}_recount as (
    select * from {{ m }}_service union all select * from {{ m }}_priority
),
{% endfor %}
mart as (
    select department, period_type, period_start, area, service,
           coalesce(priority, '-') as priority,
           {% for m, start in metrics %}
           {{ m }}_n_total, {{ m }}_n_both, {{ m }}_n_zero, {{ m }}_n_used, {{ m }}_median_s, {{ m }}_p90_s{{ ',' if not loop.last }}
           {% endfor %}
    from {{ ref('mart_response_time') }}
)
{% for m, start in metrics %}
select '{{ m }}' as metric, coalesce(r.department, x.department) as department,
       coalesce(r.period_type, x.period_type) as period_type,
       coalesce(r.period_start, x.period_start) as period_start,
       coalesce(r.area, x.area) as area, coalesce(r.service, x.service) as service,
       coalesce(r.priority, x.priority) as priority
from {{ m }}_recount r
full outer join mart x using (department, period_type, period_start, area, service, priority)
where x.department is null
   or x.{{ m }}_n_total  is distinct from coalesce(r.n_total, 0)
   or x.{{ m }}_n_both   is distinct from coalesce(r.n_both, 0)
   or x.{{ m }}_n_zero   is distinct from coalesce(r.n_zero, 0)
   or x.{{ m }}_n_used   is distinct from coalesce(r.n_used, 0)
   or x.{{ m }}_median_s is distinct from r.median_s
   or x.{{ m }}_p90_s    is distinct from r.p90_s
{{ 'union all' if not loop.last }}
{% endfor %}
