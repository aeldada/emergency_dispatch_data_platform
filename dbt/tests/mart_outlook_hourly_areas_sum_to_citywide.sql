-- Per hour and service, the 42 area rows add up exactly to the Citywide row.
-- Passes with 0 rows.
with areas as (
    select hour_utc, department, service_source_value,
           sum(expected_calls) as area_sum, count(*) as n_areas
    from {{ ref('mart_outlook_hourly') }}
    where area <> 'Citywide'
    group by 1, 2, 3
)
select c.hour_utc, c.department, c.service_source_value,
       c.expected_calls as citywide, a.area_sum, a.n_areas
from {{ ref('mart_outlook_hourly') }} c
left join areas a using (hour_utc, department, service_source_value)
where c.area = 'Citywide'
  and (a.area_sum is distinct from c.expected_calls or a.n_areas <> 42)
