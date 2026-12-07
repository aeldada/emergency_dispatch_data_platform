-- Plain average of demand calls per hour by rain class and service, with the number of hours.
select
    service_name,
    rain_class,
    rain_class_sort_order,
    round(avg(demand_calls), 2) as average_calls_per_hour,
    count(*)                    as hours
from marts.mart_weather_demand_hourly
where department = {{department}}
  and year between {{from_year}} and {{to_year}}
group by service_name, rain_class, rain_class_sort_order
order by service_name, rain_class_sort_order
