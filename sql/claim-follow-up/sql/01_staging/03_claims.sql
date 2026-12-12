-- Claim Control Worksheet: drop rows exported twice, type every column, normalize the Y/N flags,
-- and quarantine claims that can't be aged or priced.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #claims_typed, #claims_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.claim_control_worksheet   -- overlapping pulls export the same row twice
)
SELECT
    TRY_CAST(dbo.clean_text(d.[Claim #]) AS bigint)            AS claim_no,
    dbo.clean_key(d.[FURC Code])                               AS furc_code,
    dbo.clean_key(d.[Carrier Code])                            AS carrier_code,
    dbo.clean_key(d.[Plan Code])                               AS plan_code,
    dbo.clean_key(d.[Svc Cntr Code])                           AS svc_cntr_code,
    TRY_CAST(dbo.clean_text(d.[Pat #]) AS int)                 AS pat_no,
    dbo.parse_date(d.[Service Date])                           AS service_date,
    dbo.parse_date(d.[Bill Date])                              AS bill_date,       -- blank = never billed
    dbo.parse_money(d.[Amount Billed])                         AS amount_billed,
    dbo.parse_money(d.[Amount Balance])                        AS amount_balance,
    dbo.parse_date(d.[Date Added to Claim Control])            AS date_added,
    dbo.parse_date(d.[Snooze Date])                            AS snooze_date,
    -- the flag columns come as Y, Yes, TRUE, N, No, FALSE or blank
    CASE WHEN UPPER(dbo.clean_text(d.[Denied?])) IN ('Y', 'YES', 'TRUE', '1') THEN 1 ELSE 0 END    AS is_denied,
    CASE WHEN UPPER(dbo.clean_text(d.[Rejections])) IN ('Y', 'YES', 'TRUE', '1') THEN 1 ELSE 0 END AS is_rejection,
    dbo.clean_key(d.[Tracking Number])                         AS tracking_number,
    dbo.clean_text(d.[Bill Date])                              AS bill_date_text,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #claims_typed
FROM deduped AS d;

SELECT
    t.*,
    -- first rule that fails wins, so each rejected row carries one clear reason
    CAST(CASE
        WHEN t.claim_no IS NULL                                   THEN 'missing Claim #'
        WHEN t.service_date IS NULL                               THEN 'unparseable Service Date'
        WHEN t.date_added IS NULL                                 THEN 'unparseable Date Added to Claim Control'
        WHEN t.bill_date IS NULL AND t.bill_date_text IS NOT NULL THEN 'unparseable Bill Date'
        WHEN t.amount_billed IS NULL OR t.amount_balance IS NULL  THEN 'unparseable amount'
        WHEN f.furc_code IS NULL                                  THEN 'unknown FURC Code'
        WHEN p.plan_code IS NULL                                  THEN 'unknown Plan Code'
    END AS varchar(100)) AS reject_reason
INTO #claims_checked
FROM #claims_typed AS t
LEFT JOIN staging.furc_codes AS f ON f.furc_code = t.furc_code
LEFT JOIN staging.payers     AS p ON p.plan_code = t.plan_code;

-- same claim twice with different content: can't tell which row is current
WITH k AS (
    SELECT reject_reason, COUNT(*) OVER (PARTITION BY claim_no) AS n FROM #claims_checked WHERE reject_reason IS NULL
)
UPDATE k SET reject_reason = 'Claim # exported twice with different values' WHERE n > 1;

DROP TABLE IF EXISTS staging.claims;
SELECT claim_no, furc_code, carrier_code, plan_code, svc_cntr_code, pat_no, service_date, bill_date, amount_billed,
       amount_balance, date_added, snooze_date, is_denied, is_rejection, tracking_number
INTO staging.claims
FROM #claims_checked
WHERE reject_reason IS NULL;

CREATE UNIQUE CLUSTERED INDEX ix_claims ON staging.claims (claim_no);

INSERT INTO ops.rejects
SELECT 'claims', CAST(claim_no AS nvarchar(400)), reject_reason, raw_record FROM #claims_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'claims',
       (SELECT COUNT(*) FROM raw.claim_control_worksheet),
       (SELECT COUNT(*) FROM raw.claim_control_worksheet) - (SELECT COUNT(*) FROM #claims_typed),
       (SELECT COUNT(*) FROM #claims_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.claims);
GO
