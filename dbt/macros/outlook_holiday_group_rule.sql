{#
  Holiday group of a date by the US federal holiday rules, on actual dates (observed
  weekday dates are not holidays), plus 24 and 31 December:
    major closure          Thanksgiving (4th Thursday of November), 25 December, 1 January
    eve                    24 December, 31 December
    other federal holiday  3rd Monday of January and of February, last Monday of May,
                           19 June from 2021, 4 July, 1st Monday of September,
                           2nd Monday of October, 11 November
  Null on every other date. Used by tests that check outlook_holiday_calendar and
  recompute the department outlook independently of it.
#}
{% macro outlook_holiday_group_rule(date_expression) %}
    case
        when (extract(month from {{ date_expression }}) = 12 and extract(day from {{ date_expression }}) = 25)
          or (extract(month from {{ date_expression }}) = 1 and extract(day from {{ date_expression }}) = 1)
          or (extract(month from {{ date_expression }}) = 11 and extract(isodow from {{ date_expression }}) = 4
              and extract(day from {{ date_expression }}) between 22 and 28)
            then 'major closure'
        when extract(month from {{ date_expression }}) = 12 and extract(day from {{ date_expression }}) in (24, 31)
            then 'eve'
        when (extract(month from {{ date_expression }}) in (1, 2) and extract(isodow from {{ date_expression }}) = 1
              and extract(day from {{ date_expression }}) between 15 and 21)
          or (extract(month from {{ date_expression }}) = 5 and extract(isodow from {{ date_expression }}) = 1
              and extract(day from {{ date_expression }}) >= 25)
          or (extract(month from {{ date_expression }}) = 6 and extract(day from {{ date_expression }}) = 19
              and extract(year from {{ date_expression }}) >= 2021)
          or (extract(month from {{ date_expression }}) = 7 and extract(day from {{ date_expression }}) = 4)
          or (extract(month from {{ date_expression }}) = 9 and extract(isodow from {{ date_expression }}) = 1
              and extract(day from {{ date_expression }}) <= 7)
          or (extract(month from {{ date_expression }}) = 10 and extract(isodow from {{ date_expression }}) = 1
              and extract(day from {{ date_expression }}) between 8 and 14)
          or (extract(month from {{ date_expression }}) = 11 and extract(day from {{ date_expression }}) = 11)
            then 'other federal holiday'
    end
{% endmacro %}
