{#
  police_call_incremental holds exactly the rows of police_call.

  Returns one row per difference, labelled by kind:
    missing from incremental    a police_call row (all columns) that police_call_incremental does not have
    extra in incremental        a police_call_incremental row (all columns) that police_call does not have
    duplicate in incremental    a cad_number with more than one row in police_call_incremental
  EXCEPT ALL compares every column and keeps duplicates; both models select the same columns in the same
  order (police_call_incremental uses on_schema_change = fail). Duplicates in police_call are covered by
  its own unique test.

  Severity warn: a difference marks the pipeline run as warning and does not fail the build of the
  official tables. The number of differences is the test's failures count in ops.dbt_node_result.
#}

{{ config(severity='warn') }}

with missing_from_incremental as (

    select 'missing from incremental' as kind, cad_number
    from (
        select * from {{ ref('police_call') }}
        except all
        select * from {{ ref('police_call_incremental') }}
    ) m

),

extra_in_incremental as (

    select 'extra in incremental' as kind, cad_number
    from (
        select * from {{ ref('police_call_incremental') }}
        except all
        select * from {{ ref('police_call') }}
    ) e

),

duplicate_in_incremental as (

    select 'duplicate in incremental' as kind, cad_number
    from {{ ref('police_call_incremental') }}
    group by cad_number
    having count(*) > 1

)

select * from missing_from_incremental
union all
select * from extra_in_incremental
union all
select * from duplicate_in_incremental
