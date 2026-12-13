-- One row per agent per working day: time logged in (phone system) next to call activity (dialer).
-- FULL OUTER JOIN so a day with logins and no calls, or calls and no login record, still shows up.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.agent_daily;

WITH logged AS (
    SELECT agent_id, CAST(login_ts AS date) AS work_date, SUM(DATEDIFF(second, login_ts, logout_ts)) AS logged_seconds
    FROM staging.sessions
    GROUP BY agent_id, CAST(login_ts AS date)
),
activity AS (
    SELECT
        agent_id,
        call_date                                                  AS work_date,
        COUNT(*)                                                   AS dials,
        COUNT(CASE WHEN is_contact = 1 THEN 1 END)                 AS contacts,
        COUNT(CASE WHEN is_pickup = 1 THEN 1 END)                  AS pickups,
        COUNT(CASE WHEN is_conversation = 1 THEN 1 END)            AS conversations,
        COUNT(CASE WHEN is_open = 1 THEN 1 END)                    AS open_to_talk,
        COUNT(CASE WHEN is_qualified = 1 THEN 1 END)               AS qualified,
        SUM(CASE WHEN is_contact = 1 THEN talk_seconds END)        AS contact_talk_seconds,
        SUM(handle_seconds)                                        AS handle_seconds
    FROM build.fct_calls
    GROUP BY agent_id, call_date
)
SELECT
    COALESCE(g.agent_id, a.agent_id)     AS agent_id,
    COALESCE(g.work_date, a.work_date)   AS work_date,
    COALESCE(g.logged_seconds, 0)        AS logged_seconds,
    COALESCE(a.dials, 0)                 AS dials,
    COALESCE(a.contacts, 0)              AS contacts,
    COALESCE(a.pickups, 0)               AS pickups,
    COALESCE(a.conversations, 0)         AS conversations,
    COALESCE(a.open_to_talk, 0)          AS open_to_talk,
    COALESCE(a.qualified, 0)             AS qualified,
    COALESCE(a.contact_talk_seconds, 0)  AS contact_talk_seconds,
    COALESCE(a.handle_seconds, 0)        AS handle_seconds
INTO build.agent_daily
FROM logged AS g
FULL OUTER JOIN activity AS a ON a.agent_id = g.agent_id AND a.work_date = g.work_date;
GO
