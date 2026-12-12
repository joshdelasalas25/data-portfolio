-- Ledger: drop re-exported rows, type every column, split modifiers off procedure codes,
-- and quarantine rows that can't be tied to a charge.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #txn_typed, #txn_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.waterfall_summary   -- overlapping pulls export the same row twice
)
SELECT
    dbo.clean_key(d.[Practice Code])                          AS practice_code,
    TRY_CAST(dbo.clean_text(d.[Acct Nbr]) AS int)             AS acct_nbr,
    TRY_CAST(dbo.clean_text(d.[Pat Person Nbr]) AS int)       AS pat_person_nbr,
    TRY_CAST(dbo.clean_text(d.[Charge SID]) AS bigint)        AS charge_sid,
    TRY_CAST(dbo.clean_text(d.[PaymentSID]) AS bigint)        AS payment_sid,
    TRY_CAST(dbo.clean_text(d.[Chg Activity Cnt]) AS int)     AS activity_cnt,
    dbo.clean_text(d.[Record Type Desc])                      AS record_type,
    dbo.parse_date(d.[Date Svc From])                         AS service_date,
    dbo.parse_date(d.[Date Post])                             AS post_date,
    -- the export glues modifiers onto the code ('20610RT'); the first 5 characters are the CPT/HCPCS code
    LEFT(dbo.clean_key(d.[Procedure Code]), 5)                AS procedure_code,
    NULLIF(SUBSTRING(dbo.clean_key(d.[Procedure Code]), 6, 10), '') AS modifier,
    TRY_CAST(dbo.clean_text(d.[Units]) AS int)                AS units,
    dbo.clean_text(d.[Credited Prov Name])                    AS provider_name,
    dbo.clean_key(d.[Svc Cntr Code])                          AS svc_cntr_code,
    dbo.clean_key(d.[Credited Carrier Code])                  AS carrier_code,
    dbo.clean_key(d.[Credited Plan Code])                     AS plan_code,
    dbo.clean_text(d.[Resp Party Type])                       AS resp_party,
    dbo.parse_money(d.[Amount Charge])                        AS charge_amount,
    dbo.parse_money(d.[Total Receipts])                       AS receipt_amount,
    dbo.parse_money(d.[Amount Adjust])                        AS adjustment_amount,
    dbo.clean_key(d.[GL Acct Tag])                            AS gl_acct_tag,
    dbo.parse_money(d.[Amt Approved])                         AS amt_approved,
    dbo.parse_money(d.[Pat Resp Amt])                         AS pat_resp_amount,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #txn_typed
FROM deduped AS d;

-- Charges present in the export. A payment or adjustment on any other charge can't be placed.
DECLARE @charges TABLE (charge_sid bigint PRIMARY KEY);
INSERT INTO @charges SELECT DISTINCT charge_sid FROM #txn_typed WHERE record_type = 'Charge' AND charge_sid IS NOT NULL;

SELECT
    t.*,
    -- first rule that fails wins, so each rejected row carries one clear reason
    CASE
        WHEN t.charge_sid IS NULL                                      THEN 'missing Charge SID'
        WHEN t.post_date IS NULL                                       THEN 'unparseable Date Post'
        WHEN t.service_date IS NULL                                    THEN 'unparseable Date Svc From'
        WHEN t.record_type NOT IN ('Charge', 'Payment', 'Adjustment')  THEN 'unknown Record Type Desc'
        WHEN t.charge_amount IS NULL OR t.receipt_amount IS NULL
          OR t.adjustment_amount IS NULL                               THEN 'unparseable amount'
        WHEN c.charge_sid IS NULL                                      THEN 'no charge row for this Charge SID'
    END AS reject_reason
INTO #txn_checked
FROM #txn_typed AS t
LEFT JOIN @charges AS c ON c.charge_sid = t.charge_sid;

-- same transaction key twice among usable rows, different content: can't tell which version is right
WITH k AS (
    SELECT reject_reason, COUNT(*) OVER (PARTITION BY charge_sid, activity_cnt) AS n
    FROM #txn_checked WHERE reject_reason IS NULL
)
UPDATE k SET reject_reason = 'Charge SID + activity reused' WHERE n > 1;

DROP TABLE IF EXISTS staging.transactions;
SELECT practice_code, acct_nbr, pat_person_nbr, charge_sid, payment_sid, activity_cnt, record_type, service_date,
       post_date, procedure_code, modifier, units, provider_name, svc_cntr_code, carrier_code, plan_code, resp_party,
       charge_amount, receipt_amount, adjustment_amount, gl_acct_tag, amt_approved, pat_resp_amount
INTO staging.transactions
FROM #txn_checked
WHERE reject_reason IS NULL;

CREATE UNIQUE CLUSTERED INDEX ix_txn ON staging.transactions (charge_sid, activity_cnt);

INSERT INTO ops.rejects
SELECT 'transactions', CONCAT(charge_sid, '-', activity_cnt), reject_reason, raw_record
FROM #txn_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT
    'transactions',
    (SELECT COUNT(*) FROM raw.waterfall_summary),
    (SELECT COUNT(*) FROM raw.waterfall_summary) - (SELECT COUNT(*) FROM #txn_typed),
    (SELECT COUNT(*) FROM #txn_checked WHERE reject_reason IS NOT NULL),
    (SELECT COUNT(*) FROM staging.transactions);
GO
