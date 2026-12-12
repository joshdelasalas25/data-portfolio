-- Data checks. Each one counts the rows that break a rule; 0 = pass.
-- 'error' checks stop the run in 02_gate.sql before anything is published. 'warn' checks only report.
SET NOCOUNT ON;

DROP TABLE IF EXISTS ops.check_results;
CREATE TABLE ops.check_results (
    check_name   varchar(50),
    severity     varchar(10),
    description  varchar(200),
    failing_rows int,
    checked_at   datetime2(0) DEFAULT SYSUTCDATETIME()
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'reject_rate', 'error', 'no table quarantines more than max_reject_rate of its rows', COUNT(*)
FROM ops.clean_stats CROSS JOIN ops.run_config AS cfg
WHERE rows_in > 0 AND 1.0 * rows_rejected / rows_in > cfg.max_reject_rate

UNION ALL
SELECT 'claims_unique', 'error', 'one row per Claim # in the claim fact', COUNT(*)
FROM (SELECT claim_no FROM build.fct_claims GROUP BY claim_no HAVING COUNT(*) > 1) AS d

UNION ALL
-- the control total: every claim's exported balance = billed - payments - adjustments in the payments file
SELECT 'claim_balances_tie', 'error', 'Amount Balance = billed - receipts - adjustments on every claim', COUNT(*)
FROM build.fct_claims CROSS JOIN ops.run_config AS cfg
WHERE ABS(balance - ledger_balance) > cfg.balance_tolerance

UNION ALL
SELECT 'activity_dates_valid', 'error', 'no work before a claim entered the queue or after the export date', COUNT(*)
FROM build.fct_claim_activity AS a
JOIN build.fct_claims AS c ON c.claim_no = a.claim_no
CROSS JOIN ops.run_config AS cfg
WHERE a.act_date < c.date_added OR a.act_date > cfg.as_of_date

UNION ALL
SELECT 'activity_users_known', 'error', 'every action maps to one person in dim_user', COUNT(*)
FROM build.fct_claim_activity AS a LEFT JOIN build.dim_user AS u ON u.user_key = a.user_key
WHERE u.user_key IS NULL

UNION ALL
-- a payment can credit one action at most, and the credited total can't exceed the cash
SELECT 'credit_not_double_counted', 'error', 'credited receipts = receipts on credited payments', COUNT(*)
FROM (SELECT (SELECT SUM(credited_receipts) FROM build.fct_claim_activity) AS credited,
             (SELECT SUM(receipts) FROM ops.payment_credit WHERE credited_act_at IS NOT NULL) AS cash) AS t
WHERE ABS(COALESCE(credited, 0) - COALESCE(cash, 0)) > 0.01

UNION ALL
SELECT 'scorecard_adds_up', 'error', 'biller rows sum to the team row', COUNT(*)
FROM (SELECT SUM(CASE WHEN user_key <> 'team' THEN actions ELSE 0 END) AS people,
             SUM(CASE WHEN user_key = 'team' THEN actions ELSE 0 END) AS team
      FROM build.biller_scorecard) AS t
WHERE people <> team

UNION ALL
SELECT 'guarantor_balances_tie', 'error', 'Amt Col Charges = original balance - patient payments', COUNT(*)
FROM build.fct_guarantor_accounts CROSS JOIN ops.run_config AS cfg
WHERE ABS(balance - ledger_balance) > cfg.balance_tolerance

UNION ALL
SELECT 'guarantor_dates_valid', 'error', 'no collector activity before Date In or after the export date', COUNT(*)
FROM build.fct_guarantor_activity CROSS JOIN ops.run_config AS cfg
WHERE days_since_date_in < 0 OR date_executed > cfg.as_of_date

UNION ALL
SELECT 'snooze_overdue', 'warn', 'open claims whose snooze date passed more than snooze_grace_days ago', COUNT(*)
FROM build.fct_claims WHERE snooze_overdue = 1

UNION ALL
SELECT 'notes_only', 'warn', 'open claims that need a rebill or appeal and have only had notes', COUNT(*)
FROM build.fct_claims WHERE notes_only = 1

UNION ALL
SELECT 'not_billed', 'warn', 'claims in Claim Control with no Bill Date', COUNT(*)
FROM build.fct_claims WHERE not_billed = 1;
GO
