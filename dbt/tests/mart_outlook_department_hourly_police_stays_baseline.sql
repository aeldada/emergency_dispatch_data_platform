-- Police has no measured department weather effect: every Police hour has no effect and
-- its adjusted value equals the baseline. Passes with 0 rows.
select department, hour_utc, weather_effect_pct, expected_calls, adjusted_expected_calls
from {{ ref('mart_outlook_department_hourly') }}
where department = 'Police'
  and (weather_effect_pct is not null
       or adjusted_expected_calls <> expected_calls
       or weather_value_type <> 'baseline')
