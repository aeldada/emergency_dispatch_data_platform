-- Demand calls and precipitation per local hour over the last N days of weather data.
-- weather_may_change marks hours whose weather can still be revised by the next load.
select
    hour_local,
    sum(demand_calls)             as calls,
    max(precipitation_mm)         as rain_mm,
    bool_or(is_within_reload_window) as weather_may_change
from marts.mart_weather_demand_hourly
where department = {{department}}
  and date_local > (select max(date_local) from marts.mart_weather_demand_hourly) - {{days}}
  [[and service_name = {{service}}]]
group by hour_local
order by hour_local
