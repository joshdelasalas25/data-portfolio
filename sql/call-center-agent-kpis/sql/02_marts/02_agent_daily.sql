-- One row per agent per working day: time logged in (phone system) next to call activity (dialer).
-- FULL OUTER JOIN so a day with logins and no calls, or calls and no login record, still shows up.

CREATE OR REPLACE TABLE marts.agent_daily AS
WITH logged AS (
    SELECT agent_id, login_ts::DATE AS work_date, sum(date_diff('second', login_ts, logout_ts)) AS logged_seconds
    FROM staging.sessions
    GROUP BY ALL
),
activity AS (
    SELECT
        agent_id,
        call_date                                          AS work_date,
        count(*)                                           AS dials,
        count(*) FILTER (WHERE is_contact)                 AS contacts,
        count(*) FILTER (WHERE is_qualified)               AS qualified,
        sum(talk_seconds) FILTER (WHERE is_contact)        AS contact_talk_seconds,
        sum(handle_seconds)                                AS handle_seconds
    FROM marts.fct_calls
    GROUP BY ALL
)
SELECT
    agent_id,
    work_date,
    coalesce(logged_seconds, 0)        AS logged_seconds,
    coalesce(dials, 0)                 AS dials,
    coalesce(contacts, 0)              AS contacts,
    coalesce(qualified, 0)             AS qualified,
    coalesce(contact_talk_seconds, 0)  AS contact_talk_seconds,
    coalesce(handle_seconds, 0)        AS handle_seconds
FROM logged
FULL OUTER JOIN activity USING (agent_id, work_date);
