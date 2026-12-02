-- The fact has exactly one row per Silver fire/EMS call. Passes with 0 rows.
select (select count(*) from {{ ref('fct_fire_call') }}) as fact_rows,
       (select count(*) from {{ ref('fire_ems_call') }}) as silver_rows
where (select count(*) from {{ ref('fct_fire_call') }})
   <> (select count(*) from {{ ref('fire_ems_call') }})
