-- Weekly KPIs per agent, with week-over-week change, a 4-week rolling qualification rate,
-- rank inside the team and quartile across the floor. This is the coaching view.

CREATE OR REPLACE TABLE marts.agent_weekly AS
WITH weekly AS (
    SELECT
        d.agent_id,
        a.agent_name,
        a.team,
        date_trunc('week', d.work_date)::DATE  AS week_start,
        sum(d.logged_seconds)                  AS logged_seconds,
        sum(d.dials)                           AS dials,
        sum(d.contacts)                        AS contacts,
        sum(d.qualified)                       AS qualified,
        sum(d.handle_seconds)                  AS handle_seconds
    FROM marts.agent_daily AS d
    JOIN staging.agents    AS a USING (agent_id)
    GROUP BY ALL
),
rates AS (
    SELECT
        *,
        round(dials     / nullif(logged_seconds / 3600, 0), 1)  AS dials_per_hour,
        round(contacts  / nullif(dials, 0), 3)                  AS contact_rate,
        round(qualified / nullif(contacts, 0), 3)               AS qualification_rate,
        round(qualified / nullif(logged_seconds / 3600, 0), 2)  AS qualified_per_hour,
        round(handle_seconds / nullif(logged_seconds, 0), 3)    AS occupancy
    FROM weekly
)
SELECT
    *,
    qualified_per_hour - lag(qualified_per_hour) OVER (PARTITION BY agent_id ORDER BY week_start) AS qph_change_wow,
    round(
        sum(qualified) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW)
      / nullif(sum(contacts) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW), 0)
    , 3)                                                                                            AS qualification_rate_4wk,
    rank()   OVER (PARTITION BY team, week_start ORDER BY qualified_per_hour DESC)                  AS team_rank,
    ntile(4) OVER (PARTITION BY week_start ORDER BY qualified_per_hour DESC)                        AS floor_quartile
FROM rates;
