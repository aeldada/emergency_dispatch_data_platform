-- Every forecast day of every stored snapshot has exactly one accuracy row, and there is no
-- row without a snapshot day. Passes with 0 rows.
with history_days as (
    select distinct department, issue_date, forecast_date
    from {{ ref('outlook_forecast_history') }}
)

select coalesce(h.department, a.department) as department,
       coalesce(h.issue_date, a.issue_date) as issue_date,
       coalesce(h.forecast_date, a.forecast_date) as forecast_date,
       case when a.department is null then 'missing in accuracy' else 'no snapshot day' end as problem
from history_days as h
full join {{ ref('mart_outlook_accuracy_daily') }} as a
    using (department, issue_date, forecast_date)
where h.department is null or a.department is null
