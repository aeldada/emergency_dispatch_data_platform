{#
  in_class_range: true when `value` lies in a class range with per-bound inclusive flags
  (seeds weather_rain_class, weather_gust_class; owner decision D2, 2026-12-01).
    lower: value > lower, or value = lower when lower_is_inclusive
    upper: no upper bound (null), or value < upper, or value = upper when upper_is_inclusive
  include_higher: when true, the upper bound is ignored (class and all higher classes;
  owner decision D1, P21 advisory = gusts >= 72.4 km/h incl. warning).
#}
{% macro in_class_range(value, lower, upper, lower_is_inclusive, upper_is_inclusive, include_higher='false') -%}
(
    ({{ value }} > {{ lower }} or ({{ lower_is_inclusive }} and {{ value }} = {{ lower }}))
    and (
        {{ include_higher }}
        or {{ upper }} is null
        or {{ value }} < {{ upper }}
        or ({{ upper_is_inclusive }} and {{ value }} = {{ upper }})
    )
)
{%- endmacro %}
