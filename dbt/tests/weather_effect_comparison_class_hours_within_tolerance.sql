-- G3 (provisional): recomputed class hours 2024-2025 differ from P20/P21 by at most
-- var weather_class_hours_warning_pct (2 %). Severity WARN, never error: a difference is a
-- finding for the owner and never changes the seed or the dashboard values.
-- Returns the rows above the threshold, with hours and differences.
{{ config(severity='warn') }}
select target_level, target_name, factor, class,
       reference_class_hours_2024_2025, recomputed_class_hours_2024_2025,
       class_hours_difference, class_hours_difference_pct
from {{ ref('weather_effect_comparison') }}
where class_hours_warning
