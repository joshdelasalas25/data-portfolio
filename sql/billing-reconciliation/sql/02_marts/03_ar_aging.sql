-- Accounts receivable aging: money still owed, by payer and age bucket, as of the reporting date.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.ar_aging;

WITH open_claims AS (
    SELECT
        payer_id,
        open_balance,
        CASE
            WHEN claim_age_days <= 30  THEN '0-30'
            WHEN claim_age_days <= 60  THEN '31-60'
            WHEN claim_age_days <= 90  THEN '61-90'
            WHEN claim_age_days <= 120 THEN '91-120'
            ELSE '120+'
        END AS age_bucket
    FROM build.fct_claim_reconciliation
    WHERE open_balance > 0
)
SELECT
    payer_id,
    age_bucket,
    -- sort key so reports order buckets by age instead of alphabetically
    CASE age_bucket WHEN '0-30' THEN 1 WHEN '31-60' THEN 2 WHEN '61-90' THEN 3 WHEN '91-120' THEN 4 ELSE 5 END
                                 AS age_bucket_order,
    COUNT(*)                     AS open_claims,
    ROUND(SUM(open_balance), 2)  AS open_balance
INTO build.ar_aging
FROM open_claims
GROUP BY payer_id, age_bucket;
GO
