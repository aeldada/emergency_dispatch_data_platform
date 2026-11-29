-- mart sums equal the facts, per department and measure
with m as (
  select department, sum(demand_calls) d, sum(calls_911) n911, sum(calls_hsoc) hsoc,
         sum(calls_officer_initiated) y, count(*) rows_
  from {{ ref('mart_demand_hourly') }} group by 1),
f as (
  select 'Fire/EMS'::text department, count(*) d, null::bigint n911, null::bigint hsoc, null::bigint y
  from {{ ref('fct_fire_call') }}
  union all
  select 'Police', count(*) filter (where is_demand_call), count(*) filter (where is_911_call),
         count(*) filter (where onview_flag = 'HSOC'), count(*) filter (where onview_flag = 'Y')
  from {{ ref('fct_police_call') }})
select f.department from f left join m using (department)
where m.d is distinct from f.d or m.n911 is distinct from f.n911
   or m.hsoc is distinct from f.hsoc or m.y is distinct from f.y
