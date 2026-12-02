-- Every seed weather_impact class exists in its factor's class dim (rain → dim_rain_class,
-- gust → dim_gust_class); includes_higher_classes is only used on classes that have a
-- higher class. Returns the rows that break this.
select i.factor, i.class, 'class not in its dim' as problem
from {{ ref('weather_impact') }} i
where not case i.factor
    when 'rain' then exists (select 1 from {{ ref('dim_rain_class') }} r where r.rain_class = i.class)
    when 'gust' then exists (select 1 from {{ ref('dim_gust_class') }} g where g.gust_class = i.class)
    else false
end
union all
select i.factor, i.class, 'includes_higher_classes on the top class'
from {{ ref('weather_impact') }} i
where i.includes_higher_classes
  and not exists (
      select 1 from {{ ref('dim_rain_class') }} r join {{ ref('dim_rain_class') }} h on h.sort_order > r.sort_order
      where i.factor = 'rain' and r.rain_class = i.class
      union all
      select 1 from {{ ref('dim_gust_class') }} g join {{ ref('dim_gust_class') }} h on h.sort_order > g.sort_order
      where i.factor = 'gust' and g.gust_class = i.class)
