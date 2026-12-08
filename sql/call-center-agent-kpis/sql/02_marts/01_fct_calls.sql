-- One row per dial, with the lead's source, which attempt this was, and how long the lead
-- waited for its first call.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_calls;

SELECT
    c.call_id,
    c.call_ts,
    CAST(c.call_ts AS date)                                                  AS call_date,
    c.agent_id,
    c.lead_id,
    l.source,
    ROW_NUMBER() OVER (PARTITION BY c.lead_id ORDER BY c.call_ts, c.call_id) AS attempt_number,
    -- speed to lead: lead created -> first dial, the same value on every row of the lead
    DATEDIFF(minute, l.created_ts, MIN(c.call_ts) OVER (PARTITION BY c.lead_id)) AS minutes_to_first_dial,
    c.disposition,
    c.is_contact,
    c.is_qualified,
    c.ring_seconds,
    c.talk_seconds,
    c.wrap_seconds,
    c.ring_seconds + c.talk_seconds + c.wrap_seconds                         AS handle_seconds,
    DATEDIFF(day, a.hire_date, CAST(c.call_ts AS date))                      AS tenure_days
INTO build.fct_calls
FROM staging.calls       AS c
LEFT JOIN staging.leads  AS l ON l.lead_id = c.lead_id
LEFT JOIN staging.agents AS a ON a.agent_id = c.agent_id;
GO
