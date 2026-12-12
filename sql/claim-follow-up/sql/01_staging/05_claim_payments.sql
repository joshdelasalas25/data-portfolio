-- Claim payments and adjustments. PaymentSID is the system's own key, so a row exported twice is dropped on it.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #pay_typed, #pay_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.claim_payments
)
SELECT
    TRY_CAST(dbo.clean_text(d.[PaymentSID]) AS bigint)  AS payment_sid,
    TRY_CAST(dbo.clean_text(d.[Claim #]) AS bigint)     AS claim_no,
    dbo.parse_date(d.[Date Post])                       AS post_date,
    dbo.parse_money(d.[Total Receipts])                 AS receipts,
    dbo.parse_money(d.[Amount Adjust])                  AS adjustments,
    dbo.clean_key(d.[GL Acct Tag])                      AS gl_acct_tag,   -- CONTR contractual, DENWO denial, TFWO timely filing
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #pay_typed
FROM deduped AS d;

SELECT
    t.*,
    CAST(CASE
        WHEN t.payment_sid IS NULL                          THEN 'missing PaymentSID'
        WHEN t.post_date IS NULL                            THEN 'unparseable Date Post'
        WHEN t.receipts IS NULL OR t.adjustments IS NULL    THEN 'unparseable amount'
        WHEN c.claim_no IS NULL                             THEN 'claim not in Claim Control'
    END AS varchar(100)) AS reject_reason
INTO #pay_checked
FROM #pay_typed AS t
LEFT JOIN staging.claims AS c ON c.claim_no = t.claim_no;

WITH k AS (
    SELECT reject_reason, COUNT(*) OVER (PARTITION BY payment_sid) AS n FROM #pay_checked WHERE reject_reason IS NULL
)
UPDATE k SET reject_reason = 'PaymentSID exported twice with different values' WHERE n > 1;

DROP TABLE IF EXISTS staging.claim_payments;
SELECT payment_sid, claim_no, post_date, receipts, adjustments, gl_acct_tag
INTO staging.claim_payments
FROM #pay_checked
WHERE reject_reason IS NULL;

CREATE UNIQUE CLUSTERED INDEX ix_payments ON staging.claim_payments (payment_sid);
CREATE INDEX ix_payments_claim ON staging.claim_payments (claim_no, post_date);

INSERT INTO ops.rejects
SELECT 'claim_payments', CAST(payment_sid AS nvarchar(400)), reject_reason, raw_record
FROM #pay_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'claim_payments',
       (SELECT COUNT(*) FROM raw.claim_payments),
       (SELECT COUNT(*) FROM raw.claim_payments) - (SELECT COUNT(*) FROM #pay_typed),
       (SELECT COUNT(*) FROM #pay_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.claim_payments);
GO
