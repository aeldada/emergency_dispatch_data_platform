-- Per hour and service, the adjusted values of the 42 area rows add up to the adjusted
-- Citywide value. Returns the hours and services that differ by more than the tolerance.
with areas as (
    select hour_utc, department, service_source_value,
           sum(adjusted_expected_calls) as area_sum, count(*) as n_areas
    from {{ ref('mart_outlook_weather_adjusted') }}
    where area <> 'Citywide'
    group by 1, 2, 3
)
select c.hour_utc, c.department, c.service_source_value,
       c.adjusted_expected_calls as citywide, a.area_sum, a.n_areas
from {{ ref('mart_outlook_weather_adjusted') }} c
left join areas a using (hour_utc, department, service_source_value)
where c.area = 'Citywide'
  and (a.area_sum is null
       or abs(a.area_sum - c.adjusted_expected_calls) > {{ var('decimal_comparison_tolerance') }}
       or a.n_areas <> 42)
