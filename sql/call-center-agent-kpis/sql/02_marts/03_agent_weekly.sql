-- Weekly KPIs per agent, with week-over-week change, a 4-week rolling qualification rate,
-- rank inside the team and quartile across the floor. This is the coaching view.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.agent_weekly;

WITH weekly AS (
    SELECT
        d.agent_id,
        a.agent_name,
        a.team,
        DATETRUNC(iso_week, d.work_date)       AS week_start,      -- Monday
        SUM(d.logged_seconds)                  AS logged_seconds,
        SUM(d.dials)                           AS dials,
        SUM(d.contacts)                        AS contacts,
        SUM(d.qualified)                       AS qualified,
        SUM(d.handle_seconds)                  AS handle_seconds
    FROM build.agent_daily AS d
    JOIN staging.agents    AS a ON a.agent_id = d.agent_id
    GROUP BY d.agent_id, a.agent_name, a.team, DATETRUNC(iso_week, d.work_date)
),
rates AS (
    -- CAST to float: integer / integer would truncate to 0
    SELECT
        *,
        ROUND(CAST(dials AS float)     / NULLIF(logged_seconds / 3600.0, 0), 1)  AS dials_per_hour,
        ROUND(CAST(contacts AS float)  / NULLIF(dials, 0), 3)                    AS contact_rate,
        ROUND(CAST(qualified AS float) / NULLIF(contacts, 0), 3)                 AS qualification_rate,
        ROUND(CAST(qualified AS float) / NULLIF(logged_seconds / 3600.0, 0), 2)  AS qualified_per_hour,
        ROUND(CAST(handle_seconds AS float) / NULLIF(logged_seconds, 0), 3)      AS occupancy
    FROM weekly
)
SELECT
    *,
    qualified_per_hour - LAG(qualified_per_hour) OVER (PARTITION BY agent_id ORDER BY week_start) AS qph_change_wow,
    ROUND(
        CAST(SUM(qualified) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW) AS float)
      / NULLIF(SUM(contacts) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW), 0)
    , 3)                                                                                            AS qualification_rate_4wk,
    RANK()   OVER (PARTITION BY team, week_start ORDER BY qualified_per_hour DESC)                  AS team_rank,
    NTILE(4) OVER (PARTITION BY week_start ORDER BY qualified_per_hour DESC, agent_id)              AS floor_quartile  -- agent_id breaks ties, so reruns agree
INTO build.agent_weekly
FROM rates;
GO
