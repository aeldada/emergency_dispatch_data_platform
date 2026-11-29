-- Police-only counts are NULL on fire/EMS rows and set on police rows. Returns broken rows.
select * from {{ ref('mart_demand_hourly') }}
where (department = 'Fire/EMS' and (calls_911 is not null or calls_hsoc is not null or calls_officer_initiated is not null))
   or (department = 'Police'   and (calls_911 is null or calls_hsoc is null or calls_officer_initiated is null))
