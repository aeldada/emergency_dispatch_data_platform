-- The fact has exactly one row per Silver police call. Passes with 0 rows.
select (select count(*) from {{ ref('fct_police_call') }}) as fact_rows,
       (select count(*) from {{ ref('police_call') }}) as silver_rows
where (select count(*) from {{ ref('fct_police_call') }})
   <> (select count(*) from {{ ref('police_call') }})
