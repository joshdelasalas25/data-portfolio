-- Claim User Productivity: drop re-exported rows, parse two timestamp formats, resolve each biller's
-- name to one key, and quarantine work logged against claims that aren't in the queue.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #act_typed, #act_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.claim_user_activity
)
SELECT
    dbo.parse_datetime(d.[Act Date])                    AS act_at,
    dbo.clean_text(d.[User Name])                       AS user_name_raw,
    CAST(dbo.lookup_key(d.[User Name]) AS nvarchar(100)) AS user_key,   -- ' BRIANNA  HOLT' and 'Brianna Holt' -> 'briannaholt'
    TRY_CAST(dbo.clean_text(d.[Claim #]) AS bigint)     AS claim_no,
    -- 'NOTE', 'note' and 'Note' are one type
    CASE UPPER(dbo.clean_text(d.[Type]))
        WHEN 'NOTE' THEN 'Note' WHEN 'REBILL' THEN 'Rebill' WHEN 'APPEAL' THEN 'Appeal'
    END                                                 AS activity_type,
    dbo.clean_text(d.[Notes])                           AS notes,
    dbo.parse_money(d.[Claim Balance])                  AS balance_at_work,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #act_typed
FROM deduped AS d;

SELECT
    t.*,
    CAST(CASE
        WHEN t.act_at IS NULL           THEN 'unparseable Act Date'
        WHEN t.user_key IS NULL OR t.user_key = '' THEN 'missing User Name'
        WHEN t.activity_type IS NULL    THEN 'unknown Type'
        WHEN c.claim_no IS NULL         THEN 'claim not in Claim Control'
        WHEN t.balance_at_work IS NULL  THEN 'unparseable Claim Balance'
    END AS varchar(100)) AS reject_reason
INTO #act_checked
FROM #act_typed AS t
LEFT JOIN staging.claims AS c ON c.claim_no = t.claim_no;

-- one biller, one claim, one minute, one type is one action; two different rows for it can't both be right
WITH k AS (
    SELECT reject_reason, COUNT(*) OVER (PARTITION BY claim_no, user_key, act_at, activity_type) AS n
    FROM #act_checked WHERE reject_reason IS NULL
)
UPDATE k SET reject_reason = 'same action exported with different values' WHERE n > 1;

DROP TABLE IF EXISTS staging.claim_activity;
SELECT act_at, user_key, user_name_raw, claim_no, activity_type, notes, balance_at_work
INTO staging.claim_activity
FROM #act_checked
WHERE reject_reason IS NULL;

CREATE UNIQUE CLUSTERED INDEX ix_activity ON staging.claim_activity (claim_no, act_at, user_key, activity_type);

INSERT INTO ops.rejects
SELECT 'claim_activity', CONCAT(claim_no, '|', user_key, '|', act_at), reject_reason, raw_record
FROM #act_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'claim_activity',
       (SELECT COUNT(*) FROM raw.claim_user_activity),
       (SELECT COUNT(*) FROM raw.claim_user_activity) - (SELECT COUNT(*) FROM #act_typed),
       (SELECT COUNT(*) FROM #act_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.claim_activity);
GO
