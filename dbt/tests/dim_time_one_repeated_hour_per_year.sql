-- Each November clock change produces exactly one repeated local hour, i.e. two
-- flagged UTC hours per year, both with local time 01:00 on a Sunday.
-- Years whose clock change lies outside the range are skipped. Passes with 0 rows.
with flagged as (
    select year, hour_local, weekday, hour_of_day
    from {{ ref('dim_time') }}
    where is_repeated_fallback_hour
)
select year, count(*) as flagged_hours,
       count(*) filter (where hour_of_day <> 1 or weekday <> 'Sunday' or extract(month from hour_local) <> 11) as wrong_place
from flagged
group by year
having count(*) <> 2
    or count(*) filter (where hour_of_day <> 1 or weekday <> 'Sunday' or extract(month from hour_local) <> 11) > 0
union all
-- a year fully inside the range with no flagged hour
select y.year, 0, 0
from (select distinct year from {{ ref('dim_time') }}) y
where not exists (select 1 from flagged f where f.year = y.year)
  and exists (select 1 from {{ ref('dim_time') }} t
              where t.year = y.year and t.date_local >= make_date(y.year, 11, 8))
