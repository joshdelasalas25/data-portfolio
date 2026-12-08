-- One row per dial, with the lead's source, which attempt this was, and how long the lead
-- waited for its first call.

CREATE OR REPLACE TABLE marts.fct_calls AS
SELECT
    c.call_id,
    c.call_ts,
    c.call_ts::DATE                                                          AS call_date,
    c.agent_id,
    c.lead_id,
    l.source,
    row_number() OVER (PARTITION BY c.lead_id ORDER BY c.call_ts, c.call_id) AS attempt_number,
    -- speed to lead: lead created -> first dial, the same value on every row of the lead
    date_diff('minute', l.created_ts, min(c.call_ts) OVER (PARTITION BY c.lead_id)) AS minutes_to_first_dial,
    c.disposition,
    c.is_contact,
    c.is_qualified,
    c.ring_seconds,
    c.talk_seconds,
    c.wrap_seconds,
    c.ring_seconds + c.talk_seconds + c.wrap_seconds                         AS handle_seconds,
    date_diff('day', a.hire_date, c.call_ts::DATE)                           AS tenure_days
FROM staging.calls       AS c
LEFT JOIN staging.leads  AS l USING (lead_id)
LEFT JOIN staging.agents AS a USING (agent_id);
