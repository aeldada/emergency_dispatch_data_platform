-- Expected baseline calls per local day and service, citywide.
select date_local, service_name, round(sum(expected_calls), 1) as expected_calls
from marts.mart_outlook_hourly
where area = 'Citywide'
  and department = {{department}}
group by date_local, service_name
order by date_local, service_name
