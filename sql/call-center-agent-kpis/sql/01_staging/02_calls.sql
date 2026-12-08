-- Dialer call log. Exports overlap at the file boundary, so some rows arrive twice; agent IDs
-- come through in mixed case; disposition labels have drifted over time ('VM Left', 'Voicemail').
-- An unknown agent or an unmapped label is kept here and caught by a check: it means the
-- reference data needs updating, not that the call is bad.

CREATE OR REPLACE TEMP TABLE calls_typed AS
WITH deduped AS (
    SELECT DISTINCT * FROM raw.dialer_calls                     -- exact duplicate rows from overlapping exports
)
SELECT
    d.call_id,
    d.call_start                                 AS raw_call_start,
    parse_dialer_ts(d.call_start)                AS call_ts,
    clean_id(d.agent_id)                         AS agent_id,
    clean_id(d.lead_id)                          AS lead_id,
    d.disposition                                AS raw_disposition,
    m.disposition,
    try_cast(m.is_contact AS BOOLEAN)            AS is_contact,
    try_cast(m.is_qualified AS BOOLEAN)          AS is_qualified,
    try_cast(d.ring_seconds AS INTEGER)          AS ring_seconds,
    try_cast(d.talk_seconds AS INTEGER)          AS talk_seconds,
    try_cast(d.wrap_seconds AS INTEGER)          AS wrap_seconds,
    CASE
        WHEN parse_dialer_ts(d.call_start) IS NULL                       THEN 'unparseable call_start'
        WHEN try_cast(d.talk_seconds AS INTEGER) < 0
          OR try_cast(d.ring_seconds AS INTEGER) < 0
          OR try_cast(d.wrap_seconds AS INTEGER) < 0                     THEN 'negative duration'
        WHEN count(*) OVER (PARTITION BY d.call_id) > 1                  THEN 'call_id repeated with different values'
    END                                          AS reject_reason
FROM deduped AS d
LEFT JOIN raw.disposition_map AS m ON m.raw_label = upper(trim(d.disposition));

CREATE OR REPLACE TABLE staging.calls AS
SELECT * EXCLUDE (reject_reason, raw_call_start) FROM calls_typed WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'dialer_calls', call_id, reject_reason,
       concat_ws(' | ', coalesce(clean_text(raw_call_start), '(blank)'), agent_id, raw_disposition, ring_seconds, talk_seconds, wrap_seconds)
FROM calls_typed WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'dialer_calls',
       (SELECT count(*) FROM raw.dialer_calls),
       (SELECT count(*) FROM raw.dialer_calls) - (SELECT count(*) FROM staging.calls),
       (SELECT count(*) FROM staging.calls),
       (SELECT count(*) FROM raw.dialer_calls) - (SELECT count(*) FROM calls_typed) || ' exact duplicates removed, '
           || (SELECT count(*) FROM calls_typed WHERE reject_reason IS NOT NULL) || ' rows quarantined';
