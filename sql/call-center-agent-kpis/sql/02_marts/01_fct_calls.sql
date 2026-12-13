-- One row per dial, with the lead's source, which attempt this was, how long the lead
-- waited for its first call, and how far down the pipeline the call got:
--   1. No pickup                     no answer, voicemail, busy
--   2. Picked up, no conversation    a wrong number, or a no within conversation_seconds
--   3. Denied                        a real conversation that ended in a no
--   4. Open                          asked to be called back
--   5. Meeting set                   qualified, meeting booked with the client's sales team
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
    c.is_pickup,
    CAST(CASE WHEN c.is_open = 1
                OR (c.is_contact = 1 AND c.talk_seconds >= cfg.conversation_seconds) THEN 1 ELSE 0 END AS bit) AS is_conversation,
    c.is_open,
    CASE
        WHEN c.is_qualified = 1                                              THEN '5. Meeting set'
        WHEN c.is_open = 1                                                   THEN '4. Open'
        WHEN c.is_contact = 1 AND c.talk_seconds >= cfg.conversation_seconds THEN '3. Denied'
        WHEN c.is_pickup = 1                                                 THEN '2. Picked up, no conversation'
        ELSE                                                                      '1. No pickup'
    END                                                                      AS call_stage,
    c.ring_seconds,
    c.talk_seconds,
    c.wrap_seconds,
    c.ring_seconds + c.talk_seconds + c.wrap_seconds                         AS handle_seconds,
    DATEDIFF(day, a.hire_date, CAST(c.call_ts AS date))                      AS tenure_days
INTO build.fct_calls
FROM staging.calls       AS c
LEFT JOIN staging.leads  AS l ON l.lead_id = c.lead_id
LEFT JOIN staging.agents AS a ON a.agent_id = c.agent_id
CROSS JOIN ops.run_config AS cfg;
GO
