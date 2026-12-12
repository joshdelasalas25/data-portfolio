-- One row per biller action, with how old the claim was when it was worked and the cash it led to.
-- Credit rule: an insurance payment goes to the last rebill or appeal on that claim in the
-- credit window before it. A note never gets credit, because a note doesn't change the claim at the payer.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_claim_activity, #credit;

-- each payment that arrived after the claim entered the queue, matched to the action that earned it
SELECT p.payment_sid, p.claim_no, p.post_date, p.receipts, fix.act_at AS credited_act_at, fix.user_key AS credited_user
INTO #credit
FROM staging.claim_payments AS p
JOIN staging.claims AS c ON c.claim_no = p.claim_no
CROSS JOIN ops.run_config AS cfg
OUTER APPLY (
    SELECT TOP (1) a.act_at, a.user_key
    FROM staging.claim_activity AS a
    WHERE a.claim_no = p.claim_no
      AND a.activity_type IN ('Rebill', 'Appeal')
      AND CAST(a.act_at AS date) < p.post_date
      AND DATEDIFF(day, a.act_at, p.post_date) <= cfg.credit_window_days
    ORDER BY a.act_at DESC
) AS fix
WHERE p.receipts > 0 AND p.post_date >= c.date_added;

SELECT
    ROW_NUMBER() OVER (ORDER BY a.act_at, a.claim_no, a.user_key) AS activity_id,
    a.claim_no,
    a.user_key,
    a.act_at,
    CAST(a.act_at AS date)                                           AS act_date,
    a.activity_type,
    CASE WHEN a.activity_type IN ('Rebill', 'Appeal') THEN 1 ELSE 0 END AS is_fix,
    c.furc_code,
    c.plan_code,
    c.svc_cntr_code,
    a.balance_at_work,
    DATEDIFF(day, c.service_date, a.act_at)                          AS days_since_dos,
    DATEDIFF(day, c.bill_date, a.act_at)                             AS days_since_bill,
    -- the productivity dashboard's aging buckets, by date of service
    CASE WHEN DATEDIFF(day, c.service_date, a.act_at) <= 30  THEN '0-30'
         WHEN DATEDIFF(day, c.service_date, a.act_at) <= 60  THEN '31-60'
         WHEN DATEDIFF(day, c.service_date, a.act_at) <= 90  THEN '61-90'
         WHEN DATEDIFF(day, c.service_date, a.act_at) <= 120 THEN '91-120'
         ELSE 'Over 120' END                                         AS dos_age_bucket,
    COALESCE(cr.credited_receipts, 0)                                AS credited_receipts,
    a.notes
INTO build.fct_claim_activity
FROM staging.claim_activity AS a
JOIN staging.claims AS c ON c.claim_no = a.claim_no
LEFT JOIN (
    SELECT claim_no, credited_user, credited_act_at, SUM(receipts) AS credited_receipts
    FROM #credit WHERE credited_act_at IS NOT NULL
    GROUP BY claim_no, credited_user, credited_act_at
) AS cr ON cr.claim_no = a.claim_no AND cr.credited_user = a.user_key AND cr.credited_act_at = a.act_at
       AND a.activity_type IN ('Rebill', 'Appeal');

CREATE UNIQUE CLUSTERED INDEX ix_fca ON build.fct_claim_activity (activity_id);

-- kept for the no-double-credit check
DROP TABLE IF EXISTS ops.payment_credit;
SELECT payment_sid, claim_no, post_date, receipts, credited_act_at, credited_user INTO ops.payment_credit FROM #credit;
GO
