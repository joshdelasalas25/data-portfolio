-- Dialer call log. Exports overlap at the file boundary, so some rows arrive twice; agent IDs
-- come through in mixed case; disposition labels have drifted over time ('VM Left', 'Voicemail').
-- An unknown agent or an unmapped label is kept here and caught by a check: it means the
-- reference data needs updating, not that the call is bad.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #calls_typed;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.dialer_calls                     -- exact duplicate rows from overlapping exports
)
SELECT
    d.call_id,
    d.call_start                                 AS raw_call_start,
    dbo.parse_dialer_ts(d.call_start)            AS call_ts,
    dbo.clean_id(d.agent_id)                     AS agent_id,
    dbo.clean_id(d.lead_id)                      AS lead_id,
    d.disposition                                AS raw_disposition,
    m.disposition,
    TRY_CAST(m.is_contact AS bit)                AS is_contact,      -- 'True' / 'False'
    TRY_CAST(m.is_qualified AS bit)              AS is_qualified,
    TRY_CAST(m.is_pickup AS bit)                 AS is_pickup,       -- someone answered, even a wrong number
    TRY_CAST(m.is_open AS bit)                   AS is_open,         -- asked for a callback or booked a meeting
    TRY_CAST(d.ring_seconds AS int)              AS ring_seconds,
    TRY_CAST(d.talk_seconds AS int)              AS talk_seconds,
    TRY_CAST(d.wrap_seconds AS int)              AS wrap_seconds,
    CASE
        WHEN dbo.parse_dialer_ts(d.call_start) IS NULL                   THEN 'unparseable call_start'
        WHEN TRY_CAST(d.talk_seconds AS int) < 0
          OR TRY_CAST(d.ring_seconds AS int) < 0
          OR TRY_CAST(d.wrap_seconds AS int) < 0                         THEN 'negative duration'
        WHEN COUNT(*) OVER (PARTITION BY d.call_id) > 1                  THEN 'call_id repeated with different values'
    END                                          AS reject_reason
INTO #calls_typed
FROM deduped AS d
LEFT JOIN raw.disposition_map AS m ON m.raw_label = UPPER(TRIM(d.disposition));

DROP TABLE IF EXISTS staging.calls;
SELECT call_id, call_ts, agent_id, lead_id, raw_disposition, disposition, is_contact, is_qualified,
       is_pickup, is_open, ring_seconds, talk_seconds, wrap_seconds
INTO staging.calls
FROM #calls_typed
WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'dialer_calls', call_id, reject_reason,
       CONCAT_WS(' | ', COALESCE(dbo.clean_text(raw_call_start), '(blank)'), agent_id, raw_disposition,
                 ring_seconds, talk_seconds, wrap_seconds)
FROM #calls_typed WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'dialer_calls',
       (SELECT COUNT(*) FROM raw.dialer_calls),
       (SELECT COUNT(*) FROM raw.dialer_calls) - (SELECT COUNT(*) FROM staging.calls),
       (SELECT COUNT(*) FROM staging.calls),
       CONCAT((SELECT COUNT(*) FROM raw.dialer_calls) - (SELECT COUNT(*) FROM #calls_typed), ' exact duplicates removed, ',
              (SELECT COUNT(*) FROM #calls_typed WHERE reject_reason IS NOT NULL), ' rows quarantined');
GO
