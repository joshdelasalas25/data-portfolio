-- Patient balances: one row per account with how fast someone reached the guarantor and what was paid,
-- plus the activity log as a fact table.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_guarantor_accounts, build.fct_guarantor_activity;

SELECT a.activity_sid, a.account_no, a.user_key, a.activity_type, a.resolution, a.date_executed, a.date_scheduled,
       DATEDIFF(day, g.date_in, a.date_executed) AS days_since_date_in,
       CASE WHEN a.resolution = 'Spoke With Guarantor' THEN 1 ELSE 0 END AS is_live_contact
INTO build.fct_guarantor_activity
FROM staging.guarantor_activity AS a
JOIN staging.guarantor_accounts AS g ON g.account_no = a.account_no;

WITH act AS (
    SELECT account_no,
           COUNT(*)                                                         AS activities,
           SUM(CASE WHEN activity_type = 'Phone Call' THEN 1 ELSE 0 END)    AS calls,
           MIN(date_executed)                                               AS first_activity_date,
           MIN(CASE WHEN is_live_contact = 1 THEN date_executed END)        AS first_live_contact_date,
           MAX(CASE WHEN activity_type = 'Payment Plan' THEN 1 ELSE 0 END)  AS has_payment_plan
    FROM build.fct_guarantor_activity GROUP BY account_no
),
pay AS (
    SELECT account_no, SUM(receipts) AS collected, MIN(post_date) AS first_payment_date
    FROM staging.guarantor_payments GROUP BY account_no
)
SELECT
    g.account_no, g.practice_name, g.agent_key, g.date_in, g.original_balance,
    COALESCE(p.collected, 0)                                    AS collected,
    g.balance,
    g.original_balance - COALESCE(p.collected, 0)               AS ledger_balance,
    COALESCE(a.activities, 0) AS activities, COALESCE(a.calls, 0) AS calls,
    a.first_activity_date, a.first_live_contact_date, p.first_payment_date,
    DATEDIFF(day, g.date_in, a.first_live_contact_date)          AS days_to_live_contact,
    -- how old the balance was when someone first reached the guarantor
    CASE WHEN a.first_live_contact_date IS NULL                          THEN 'Never reached'
         WHEN DATEDIFF(day, g.date_in, a.first_live_contact_date) <= 14  THEN '0-14 days'
         WHEN DATEDIFF(day, g.date_in, a.first_live_contact_date) <= 30  THEN '15-30 days'
         WHEN DATEDIFF(day, g.date_in, a.first_live_contact_date) <= 60  THEN '31-60 days'
         ELSE 'Over 60 days' END                                AS contact_bucket,
    COALESCE(a.has_payment_plan, 0)                             AS has_payment_plan,
    CASE WHEN g.balance < 0.005 THEN 'Paid in full'
         WHEN COALESCE(p.collected, 0) > 0 THEN 'Partly paid'
         ELSE 'Unpaid' END                                      AS account_status,
    DATEDIFF(day, g.date_in, cfg.as_of_date)                    AS days_since_date_in,
    -- the Guarantor Collections aging columns, on what is still owed
    CASE WHEN DATEDIFF(day, g.date_in, cfg.as_of_date) <= 30  THEN '0-30'
         WHEN DATEDIFF(day, g.date_in, cfg.as_of_date) <= 60  THEN '31-60'
         WHEN DATEDIFF(day, g.date_in, cfg.as_of_date) <= 90  THEN '61-90'
         WHEN DATEDIFF(day, g.date_in, cfg.as_of_date) <= 120 THEN '91-120'
         ELSE 'Over 120' END                                    AS age_bucket
INTO build.fct_guarantor_accounts
FROM staging.guarantor_accounts AS g
LEFT JOIN act AS a ON a.account_no = g.account_no
LEFT JOIN pay AS p ON p.account_no = g.account_no
CROSS JOIN ops.run_config AS cfg;

CREATE UNIQUE CLUSTERED INDEX ix_fga ON build.fct_guarantor_accounts (account_no);
GO
