{#
  The baseline outlook's averaging window, one row per department:
    newest_date       = the department's newest local day in mart_demand_hourly (still filling)
    window_end_date   = the day before: the department's last complete day
    window_start_date = window_end_date - (7 x outlook_window_weeks - 1), so the window holds
                        exactly outlook_window_weeks whole weeks (52 weeks = 364 local days)
  Used by outlook_left_out_days and mart_outlook_hourly so both use the same window.
#}
{% macro outlook_window() %}
    select
        department,
        newest_date,
        (newest_date - 1)                                                   as window_end_date,
        (newest_date - 1 - (7 * {{ var('outlook_window_weeks') }} - 1))     as window_start_date,
        {{ var('outlook_window_weeks') }}                                   as window_weeks
    from (
        select department, max(date_local) as newest_date
        from {{ ref('mart_demand_hourly') }}
        group by department
    ) newest
{% endmacro %}
