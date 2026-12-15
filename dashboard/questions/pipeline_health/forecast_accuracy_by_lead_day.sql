-- Forecast accuracy per department and lead day (1-7) over the latest 28 scored issue dates
-- of each lead day (marts.mart_outlook_accuracy_kpi). WAPE and bias of the department outlook
-- and of the legacy 52-week value on the same days; the weather-adjusted WAPE (experimental)
-- next to the baseline WAPE on exactly the days that have an adjusted value.
select
    department,
    lead_day,
    window_status,
    round(wape_pct, 1)                    as wape_pct,
    round(bias_pct, 1)                    as bias_pct,
    round(legacy_wape_pct, 1)             as legacy_wape_pct,
    round(adjusted_wape_pct, 1)           as adjusted_wape_pct,
    round(baseline_wape_pct_same_days, 1) as baseline_wape_pct_same_days,
    adjusted_label
from marts.mart_outlook_accuracy_kpi
where breakdown = 'lead day'
order by department, lead_day
