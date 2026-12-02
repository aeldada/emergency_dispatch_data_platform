-- dim_rain_class reproduces p20_rerun.py's operators on fixed examples (D2):
--   none p = 0; very light p > 0 and p < 0.254; light p >= 0.254 and p < 2.54;
--   moderate p >= 2.54 and p <= 7.62; heavy p > 7.62.
-- Returns the examples that land in another class (or in none).
with cases(value, expected_class) as (
    values (0.0, 'none'), (0.0001, 'very light'), (0.1, 'very light'), (0.254, 'light'),
           (2.5, 'light'), (2.54, 'moderate'), (7.62, 'moderate'), (7.63, 'heavy'), (50.0, 'heavy')
)
select c.value, c.expected_class, string_agg(r.rain_class, ', ') as actual_classes
from cases c
left join {{ ref('dim_rain_class') }} r
  on {{ in_class_range('c.value', 'r.lower_mm', 'r.upper_mm', 'r.lower_is_inclusive', 'r.upper_is_inclusive') }}
group by c.value, c.expected_class
having count(r.rain_class) <> 1 or max(r.rain_class) <> c.expected_class
