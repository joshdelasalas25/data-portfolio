-- Transaction fact: one row per charge, payment and adjustment. Feeds the Charges, Receipts and
-- Adjustments pages: totals by post date or service date, and the service-to-post lag ("waterfall").
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_transactions;

SELECT
    t.charge_sid * 1000 + t.activity_cnt                 AS transaction_id,   -- unique per charge activity
    t.charge_sid,
    t.activity_cnt,
    t.payment_sid,
    t.record_type,
    t.resp_party,
    t.service_date,
    t.post_date,
    t.practice_code,
    t.svc_cntr_code,
    p.provider_id,
    t.plan_code,
    t.procedure_code,
    t.modifier,
    t.units,
    t.charge_amount,
    t.receipt_amount,
    t.adjustment_amount,
    t.gl_acct_tag,
    g.adjustment_category,
    t.amt_approved,
    t.pat_resp_amount,
    l.lag_days,
    b.lag_bucket,
    b.lag_bucket_order
INTO build.fct_transactions
FROM staging.transactions AS t
LEFT JOIN build.dim_provider AS p ON p.provider_name = t.provider_name
LEFT JOIN staging.gl_accounts AS g ON g.gl_acct_tag = t.gl_acct_tag
-- days from service to posting: for charges this is charge-entry lag, for payments time to cash
CROSS APPLY (SELECT DATEDIFF(day, t.service_date, t.post_date) AS lag_days) AS l
-- 10-day buckets, the same cut the billing team reviewed each week
CROSS APPLY (SELECT
        CASE WHEN l.lag_days <= 10 THEN '0-10'  WHEN l.lag_days <= 20 THEN '11-20' WHEN l.lag_days <= 30 THEN '21-30'
             WHEN l.lag_days <= 40 THEN '31-40' WHEN l.lag_days <= 50 THEN '41-50' WHEN l.lag_days <= 60 THEN '51-60'
             ELSE 'Over 60' END AS lag_bucket,
        CASE WHEN l.lag_days <= 60 THEN (CASE WHEN l.lag_days <= 0 THEN 1 ELSE (l.lag_days + 9) / 10 END)
             ELSE 7 END AS lag_bucket_order) AS b;

CREATE UNIQUE CLUSTERED INDEX ix_fct_txn ON build.fct_transactions (transaction_id);
GO
