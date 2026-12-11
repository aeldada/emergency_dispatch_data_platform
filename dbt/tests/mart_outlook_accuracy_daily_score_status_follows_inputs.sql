-- score_status takes the first reason that applies (no actual yet, exclusion reason, legacy
-- forecast missing, scored); is_scored and the headline window follow from it. Passes with 0 rows.
select department, issue_date, forecast_date, score_status, is_scored, headline_rank, in_headline_window
from {{ ref('mart_outlook_accuracy_daily') }}
where score_status <> case
          when actual_calls is null then 'no actual yet'
          when exclusion_reason is not null then exclusion_reason
          when legacy_forecast_calls is null then 'legacy forecast missing'
          else 'scored' end
   or is_scored <> (score_status = 'scored')
   or (headline_rank is null) = is_scored
   or in_headline_window <> coalesce(headline_rank <= {{ var('accuracy_window_issue_dates') }}, false)
