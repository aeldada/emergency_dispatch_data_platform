-- Per department and lead day the window holds the latest scored issue dates, at most
-- accuracy_window_issue_dates of them, and the KPI row shows its size and first and last
-- issue date. Every department has 7 lead-day rows and 1 all-lead-days row. Passes with 0 rows.
{%- set n = var('accuracy_window_issue_dates') %}
with expected as (
    select department, lead_day, count(*) as n_dates, min(issue_date) as first_date, max(issue_date) as last_date
    from (
        select department, lead_day, issue_date,
               row_number() over (partition by department, lead_day order by issue_date desc) as recency
        from {{ ref('mart_outlook_accuracy_daily') }}
        where is_scored
    ) s
    where recency <= {{ n }}
    group by 1, 2
),

kpi as (
    select * from {{ ref('mart_outlook_accuracy_kpi') }} where breakdown = 'lead day'
)

select k.department, k.lead_day, 'window' as problem
from kpi as k
left join expected as e using (department, lead_day)
where k.issue_dates_in_window <> coalesce(e.n_dates, 0)
   or k.issue_dates_in_window > {{ n }}
   or k.first_issue_date is distinct from e.first_date
   or k.last_issue_date is distinct from e.last_date

union all

select department, null, 'rows per department'
from {{ ref('mart_outlook_accuracy_kpi') }}
group by department
having count(*) filter (where breakdown = 'lead day') <> 7
    or count(*) filter (where breakdown = 'all lead days') <> 1
