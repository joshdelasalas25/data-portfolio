-- One row per claim in Claim Control: where it stands, how old it is, and what the team did with it.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_claims, build.queue_summary;

WITH pay AS (
    SELECT claim_no,
           SUM(receipts)                                                    AS receipts,
           SUM(adjustments)                                                 AS adjustments,
           SUM(CASE WHEN gl_acct_tag = 'DENWO' THEN adjustments ELSE 0 END)  AS denial_writeoff,
           SUM(CASE WHEN gl_acct_tag = 'TFWO'  THEN adjustments ELSE 0 END)  AS timely_filing_writeoff,
           MAX(CASE WHEN receipts > 0 THEN post_date END)                   AS last_paid_date
    FROM staging.claim_payments GROUP BY claim_no
),
ordered AS (
    SELECT claim_no, user_key, act_at, activity_type,
           ROW_NUMBER() OVER (PARTITION BY claim_no ORDER BY act_at DESC, user_key) AS rn_last
    FROM staging.claim_activity
),
work AS (
    SELECT claim_no,
           COUNT(*)                                                    AS touches,
           SUM(CASE WHEN activity_type = 'Note' THEN 1 ELSE 0 END)     AS note_touches,
           SUM(CASE WHEN activity_type <> 'Note' THEN 1 ELSE 0 END)    AS fix_touches,
           MIN(CAST(act_at AS date))                                   AS first_touch_date,
           MAX(CAST(act_at AS date))                                   AS last_touch_date,
           MAX(CASE WHEN rn_last = 1 THEN user_key END)                AS last_user_key   -- who to ask about it
    FROM ordered GROUP BY claim_no
),
base AS (
    SELECT
        c.claim_no, c.furc_code, f.furc_group, f.fixing_action, c.carrier_code, c.plan_code, c.svc_cntr_code,
        s.practice_code, c.pat_no, c.service_date, c.bill_date, c.date_added, c.snooze_date,
        c.is_denied, c.is_rejection, c.tracking_number,
        CASE WHEN c.bill_date IS NULL THEN 1 ELSE 0 END                         AS not_billed,
        c.amount_billed,
        COALESCE(p.receipts, 0)                                                 AS receipts,
        COALESCE(p.adjustments, 0)                                              AS adjustments,
        COALESCE(p.denial_writeoff, 0)                                          AS denial_writeoff,
        COALESCE(p.timely_filing_writeoff, 0)                                   AS timely_filing_writeoff,
        c.amount_balance                                                        AS balance,          -- as exported
        c.amount_billed - COALESCE(p.receipts, 0) - COALESCE(p.adjustments, 0)  AS ledger_balance,   -- rebuilt
        p.last_paid_date,
        COALESCE(w.touches, 0) AS touches, COALESCE(w.note_touches, 0) AS note_touches,
        COALESCE(w.fix_touches, 0) AS fix_touches, w.first_touch_date, w.last_touch_date, w.last_user_key,
        cfg.as_of_date, cfg.snooze_grace_days
    FROM staging.claims AS c
    JOIN build.dim_furc AS f ON f.furc_code = c.furc_code
    LEFT JOIN build.dim_service_center AS s ON s.svc_cntr_code = c.svc_cntr_code
    LEFT JOIN pay AS p ON p.claim_no = c.claim_no
    LEFT JOIN work AS w ON w.claim_no = c.claim_no
    CROSS JOIN ops.run_config AS cfg
)
SELECT
    b.claim_no, b.furc_code, b.furc_group, b.carrier_code, b.plan_code, b.svc_cntr_code, b.practice_code, b.pat_no,
    b.service_date, b.bill_date, b.date_added, b.snooze_date, b.is_denied, b.is_rejection, b.tracking_number,
    b.not_billed, b.amount_billed, b.receipts, b.adjustments, b.denial_writeoff, b.timely_filing_writeoff,
    b.balance, b.ledger_balance, b.last_paid_date,
    CASE WHEN b.balance > 0.005 THEN 'Open'
         WHEN b.denial_writeoff + b.timely_filing_writeoff > 0 THEN 'Written off'
         ELSE 'Paid' END                                                        AS claim_status,
    DATEDIFF(day, b.service_date, b.as_of_date)                                 AS days_since_dos,
    DATEDIFF(day, b.bill_date, b.as_of_date)                                    AS days_since_bill,
    -- the Claim Control Worksheet's aging columns, by date of service and by bill date
    CASE WHEN DATEDIFF(day, b.service_date, b.as_of_date) < 7  THEN 'Under 7'
         WHEN DATEDIFF(day, b.service_date, b.as_of_date) <= 15 THEN '7-15'
         WHEN DATEDIFF(day, b.service_date, b.as_of_date) <= 30 THEN '16-30'
         WHEN DATEDIFF(day, b.service_date, b.as_of_date) <= 45 THEN '31-45'
         WHEN DATEDIFF(day, b.service_date, b.as_of_date) <= 60 THEN '46-60'
         ELSE 'Over 60' END                                                     AS dos_age_bucket,
    CASE WHEN b.bill_date IS NULL THEN 'Not billed'
         WHEN DATEDIFF(day, b.bill_date, b.as_of_date) < 7  THEN 'Under 7'
         WHEN DATEDIFF(day, b.bill_date, b.as_of_date) <= 15 THEN '7-15'
         WHEN DATEDIFF(day, b.bill_date, b.as_of_date) <= 30 THEN '16-30'
         WHEN DATEDIFF(day, b.bill_date, b.as_of_date) <= 45 THEN '31-45'
         WHEN DATEDIFF(day, b.bill_date, b.as_of_date) <= 60 THEN '46-60'
         ELSE 'Over 60' END                                                     AS bill_age_bucket,
    b.touches, b.note_touches, b.fix_touches, b.first_touch_date, b.last_touch_date, b.last_user_key,
    DATEDIFF(day, b.date_added, b.first_touch_date)                             AS days_to_first_touch,
    -- open, and its snooze date passed long ago: nobody's list shows it any more
    CASE WHEN b.balance > 0.005 AND b.snooze_date < DATEADD(day, -b.snooze_grace_days, b.as_of_date)
         THEN 1 ELSE 0 END                                                      AS snooze_overdue,
    -- open, needs a rebill or appeal, and has only ever had notes
    CASE WHEN b.balance > 0.005 AND b.fixing_action <> 'Note' AND b.touches > 0 AND b.fix_touches = 0
         THEN 1 ELSE 0 END                                                      AS notes_only,
    -- days the filing limit leaves for a claim that still needs a rebill
    CASE WHEN b.balance > 0.005 AND b.fixing_action = 'Rebill' AND b.fix_touches = 0 AND b.bill_date IS NOT NULL
         THEN DATEDIFF(day, b.as_of_date, DATEADD(day, py.timely_filing_days, b.bill_date)) END AS filing_days_left
INTO build.fct_claims
FROM base AS b
JOIN build.dim_payer AS py ON py.plan_code = b.plan_code;

CREATE UNIQUE CLUSTERED INDEX ix_fct_claims ON build.fct_claims (claim_no);

-- The open queue at the export date, the grid the Claim Control Worksheet shows.
SELECT practice_code, furc_group, bill_age_bucket,
       COUNT(*)                     AS open_claims,
       SUM(balance)                 AS open_balance,
       SUM(snooze_overdue)          AS snooze_overdue_claims,
       SUM(notes_only)              AS notes_only_claims
INTO build.queue_summary
FROM build.fct_claims
WHERE claim_status = 'Open'
GROUP BY practice_code, furc_group, bill_age_bucket;
GO
