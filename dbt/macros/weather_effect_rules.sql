{#
  Weather effect selection rules, shared by weather_effect_selection (per service) and
  weather_effect_department_selection (per department), so the rules are written once.

  weather_effect_class_matches: an effect matches an hour's class when it is the same
    class, or when the effect includes higher classes and the hour's class is at or above
    the effect's class.
  weather_effect_has_sign_conflict: full-period and out-of-sample values have opposite
    signs; the factor then has no effect.
  weather_effect_value: of the two values, the one with the smaller absolute value, with
    its sign; null on a sign conflict.
  weather_effect_value_used: which value weather_effect_value took ('full period' or
    'out of sample'); null on a sign conflict.
  weather_effect_larger_factor: 'rain' or 'gust', the factor whose effect has the larger
    absolute value (rain on a tie); null when neither has an effect.
#}

{% macro weather_effect_class_matches(effect_class, effect_sort_order, includes_higher, hour_class, hour_sort_order) %}
    ({{ effect_class }} = {{ hour_class }}
     or ({{ includes_higher }} and {{ hour_sort_order }} >= {{ effect_sort_order }}))
{% endmacro %}

{% macro weather_effect_has_sign_conflict(full_pct, out_of_sample_pct) %}
    ({{ full_pct }} * {{ out_of_sample_pct }} < 0)
{% endmacro %}

{% macro weather_effect_value(full_pct, out_of_sample_pct) %}
    case
        when {{ full_pct }} * {{ out_of_sample_pct }} < 0 then null
        when abs({{ full_pct }}) <= abs({{ out_of_sample_pct }}) then {{ full_pct }}
        else {{ out_of_sample_pct }}
    end
{% endmacro %}

{% macro weather_effect_value_used(full_pct, out_of_sample_pct) %}
    case
        when {{ full_pct }} * {{ out_of_sample_pct }} < 0 then null
        when abs({{ full_pct }}) <= abs({{ out_of_sample_pct }}) then 'full period'
        else 'out of sample'
    end
{% endmacro %}

{% macro weather_effect_larger_factor(rain_pct, gust_pct) %}
    case
        when {{ rain_pct }} is not null
             and ({{ gust_pct }} is null or abs({{ rain_pct }}) >= abs({{ gust_pct }}))
            then 'rain'
        when {{ gust_pct }} is not null then 'gust'
    end
{% endmacro %}
