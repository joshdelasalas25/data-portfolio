-- Accounts receivable aging: money still owed, by payer and age bucket, as of the reporting date.

CREATE OR REPLACE TABLE marts.ar_aging AS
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
    FROM marts.fct_claim_reconciliation
    WHERE open_balance > 0
)
SELECT
    payer_id,
    age_bucket,
    -- sort key so reports order buckets by age instead of alphabetically
    CASE age_bucket WHEN '0-30' THEN 1 WHEN '31-60' THEN 2 WHEN '61-90' THEN 3 WHEN '91-120' THEN 4 ELSE 5 END
                                 AS age_bucket_order,
    count(*)                     AS open_claims,
    round(sum(open_balance), 2)  AS open_balance
FROM open_claims
GROUP BY payer_id, age_bucket;
