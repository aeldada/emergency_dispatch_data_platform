-- Every local day in dim_time has 24 hours, except the spring clock-change day (23 hours)
-- and the autumn clock-change day (25 hours). First and last day are skipped: they are partial.
with days as (
    select date_local, count(*) as hours
    from {{ ref('dim_time') }}
    group by date_local
),
inner_days as (
    select * from days
    where date_local > (select min(date_local) from days)
      and date_local < (select max(date_local) from days)
)
select date_local, hours
from inner_days
where not (
       (hours = 24)
    or (hours = 23 and extract(month from date_local) = 3  and extract(dow from date_local) = 0)
    or (hours = 25 and extract(month from date_local) = 11 and extract(dow from date_local) = 0)
)
