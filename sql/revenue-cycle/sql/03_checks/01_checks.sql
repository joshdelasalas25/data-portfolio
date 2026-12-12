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
SELECT 'transactions_unique', 'error', 'one row per Charge SID and activity in the fact', COUNT(*)
FROM (SELECT transaction_id FROM build.fct_transactions GROUP BY transaction_id HAVING COUNT(*) > 1) AS d

UNION ALL
-- every ledger dollar lands in the charge fact: charges - receipts - adjustments = balance, to the cent
SELECT 'ledger_rolls_forward', 'error', 'ledger net equals the sum of charge balances', COUNT(*)
FROM (SELECT (SELECT SUM(charge_amount - receipt_amount - adjustment_amount) FROM build.fct_transactions) AS ledger,
             (SELECT SUM(balance) FROM build.fct_charges) AS charges) AS t
WHERE ABS(ledger - charges) > 0.01

UNION ALL
SELECT 'balance_split', 'error', 'insurance + patient balance = total balance on every charge', COUNT(*)
FROM build.fct_charges WHERE ABS(ins_balance + patient_balance - balance) > 0.01

UNION ALL
-- our A/R rebuilt from the ledger must match the system's own month-end report, practice by bucket
SELECT 'ar_ties_to_system_report', 'error', 'latest A/R snapshot = month-end report within tolerance', COUNT(*)
FROM (
    SELECT COALESCE(o.practice_code, e.practice_code) AS practice_code, COALESCE(o.k, e.k) AS k,
           COALESCE(o.amount, 0) AS ours, COALESCE(e.amount, 0) AS theirs
    FROM (SELECT practice_code, CONCAT('Insurance|', aging_bucket) AS k, SUM(ins_balance) AS amount
          FROM build.fct_ar_snapshot CROSS JOIN ops.run_config AS cfg
          WHERE month_end = cfg.as_of_date AND ins_balance > 0 GROUP BY practice_code, aging_bucket
          UNION ALL
          SELECT practice_code, CONCAT('Guarantor|', aging_bucket), SUM(patient_balance)
          FROM build.fct_ar_snapshot CROSS JOIN ops.run_config AS cfg
          WHERE month_end = cfg.as_of_date AND patient_balance > 0 GROUP BY practice_code, aging_bucket
          UNION ALL
          SELECT practice_code, 'Credit|Credit',
                 -SUM(CASE WHEN ins_balance < 0 THEN ins_balance ELSE 0 END + CASE WHEN patient_balance < 0 THEN patient_balance ELSE 0 END)
          FROM build.fct_ar_snapshot CROSS JOIN ops.run_config AS cfg
          WHERE month_end = cfg.as_of_date GROUP BY practice_code) AS o
    FULL JOIN (SELECT practice_code, CONCAT(resp_party, '|', aging_bucket) AS k, SUM(amount) AS amount
               FROM staging.eom_ar GROUP BY practice_code, resp_party, aging_bucket) AS e
        ON e.practice_code = o.practice_code AND e.k = o.k
) AS x CROSS JOIN ops.run_config AS cfg
WHERE ABS(x.ours - x.theirs) > cfg.tie_out_tolerance

UNION ALL
SELECT 'charges_priced', 'error', 'every insured charge has a contract rate', COUNT(*)
FROM build.fct_charges AS c JOIN build.dim_payer AS p ON p.plan_code = c.plan_code
WHERE p.financial_class <> 'Self-pay' AND c.contract_allowed IS NULL

UNION ALL
SELECT 'dimension_keys', 'error', 'every fact key exists in its dimension', COUNT(*)
FROM build.fct_transactions AS t
WHERE t.provider_id IS NULL
   OR NOT EXISTS (SELECT 1 FROM build.dim_payer AS p WHERE p.plan_code = t.plan_code)
   OR NOT EXISTS (SELECT 1 FROM build.dim_service_center AS s WHERE s.svc_cntr_code = t.svc_cntr_code)
   OR NOT EXISTS (SELECT 1 FROM build.dim_procedure AS p WHERE p.procedure_code = t.procedure_code)
   OR (t.record_type = 'Adjustment' AND t.adjustment_category IS NULL)

UNION ALL
SELECT 'dates_in_range', 'error', 'no service before posting, nothing after the as-of date', COUNT(*)
FROM build.fct_transactions CROSS JOIN ops.run_config AS cfg
WHERE post_date > cfg.as_of_date OR service_date > post_date

UNION ALL
SELECT 'denials_matched', 'error', 'every staged denial reached the denial fact', ABS(
    (SELECT COUNT(*) FROM staging.denials) - (SELECT COUNT(*) FROM build.fct_denials))

UNION ALL
-- credit balances are real (duplicate payer payments) and need refunds, but they don't stop the run
SELECT 'credit_balances', 'warn', 'charges with a credit balance to refund', COUNT(*)
FROM build.fct_charges WHERE balance < 0

UNION ALL
SELECT 'denials_at_filing_risk', 'warn', 'open denials within filing_risk_days of the payer limit', COUNT(*)
FROM build.fct_denials WHERE at_filing_risk = 1;
GO
