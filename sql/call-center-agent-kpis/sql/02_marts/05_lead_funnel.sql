-- How leads get reached: by attempt number, by speed to lead, and by hour of the week.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.contact_by_attempt, build.speed_to_lead, build.contact_heatmap;

-- Contact and qualification by attempt. The running share answers "what do we lose if we stop at N attempts?"
SELECT
    attempt_number,
    COUNT(*)                                                                   AS dials,
    COUNT(CASE WHEN is_contact = 1 THEN 1 END)                                 AS contacts,
    ROUND(CAST(COUNT(CASE WHEN is_contact = 1 THEN 1 END) AS float) / COUNT(*), 3) AS contact_rate,
    COUNT(CASE WHEN is_qualified = 1 THEN 1 END)                               AS qualified,
    ROUND(CAST(SUM(COUNT(CASE WHEN is_qualified = 1 THEN 1 END)) OVER (ORDER BY attempt_number) AS float)
        / SUM(COUNT(CASE WHEN is_qualified = 1 THEN 1 END)) OVER (), 3)        AS cumulative_share_of_qualified
INTO build.contact_by_attempt
FROM build.fct_calls
GROUP BY attempt_number;

-- Speed to lead, for leads that arrive one at a time (web forms and referrals; lists load in bulk).
WITH per_lead AS (
    SELECT
        lead_id,
        MAX(minutes_to_first_dial)                                           AS minutes_to_first_dial,
        MAX(CASE WHEN attempt_number = 1 THEN CAST(is_contact AS int) END)   AS reached_on_first_dial,
        MAX(CAST(is_qualified AS int))                                       AS qualified
    FROM build.fct_calls
    WHERE source IN ('Web form', 'Referral')
    GROUP BY lead_id
),
bucketed AS (
    SELECT
        CASE
            WHEN minutes_to_first_dial < 5    THEN '1. under 5 minutes'
            WHEN minutes_to_first_dial < 60   THEN '2. 5 to 59 minutes'
            WHEN minutes_to_first_dial < 1440 THEN '3. 1 to 24 hours'
            ELSE                                   '4. over 24 hours'
        END AS time_to_first_dial,
        reached_on_first_dial,
        qualified
    FROM per_lead
)
SELECT
    time_to_first_dial,
    COUNT(*)                                             AS leads,
    ROUND(AVG(CAST(reached_on_first_dial AS float)), 3)  AS first_dial_contact_rate,
    ROUND(AVG(CAST(qualified AS float)), 3)              AS qualified_rate
INTO build.speed_to_lead
FROM bucketed
GROUP BY time_to_first_dial;

-- Contact rate by weekday and hour: when to schedule the most dialing.
SELECT
    (DATEPART(weekday, call_ts) + @@DATEFIRST - 2) % 7 + 1                    AS weekday_num,   -- Monday = 1
    DATENAME(weekday, call_ts)                                                AS weekday,
    DATEPART(hour, call_ts)                                                   AS [hour],
    COUNT(*)                                                                  AS dials,
    ROUND(CAST(COUNT(CASE WHEN is_contact = 1 THEN 1 END) AS float) / COUNT(*), 3) AS contact_rate
INTO build.contact_heatmap
FROM build.fct_calls
GROUP BY (DATEPART(weekday, call_ts) + @@DATEFIRST - 2) % 7 + 1, DATENAME(weekday, call_ts), DATEPART(hour, call_ts)
HAVING COUNT(*) >= 50;          -- a handful of dials just after 17:00 is too few to read as a rate

-- Agent dimension for Power BI, published alongside the build.
DROP TABLE IF EXISTS build.dim_agents;
SELECT agent_id, agent_name, team, supervisor, hire_date INTO build.dim_agents FROM staging.agents;
GO
