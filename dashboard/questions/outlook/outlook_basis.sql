-- Build date, outlook days and training years of the outlook.
select
    max(as_of_date)          as built_on,
    min(date_local)          as outlook_from,
    max(date_local)          as outlook_to,
    min(training_start_year) as training_from_year,
    max(training_end_year)   as training_to_year
from marts.mart_outlook_hourly
