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
SELECT 'claims_unique', 'error', 'claim_id is unique in staging.claims', COUNT(*)
FROM (SELECT claim_id FROM staging.claims GROUP BY claim_id HAVING COUNT(*) > 1) AS d

UNION ALL
SELECT 'remits_unique', 'error', 'remit_id is unique in staging.remittances', COUNT(*)
FROM (SELECT remit_id FROM staging.remittances GROUP BY remit_id HAVING COUNT(*) > 1) AS d

UNION ALL
-- a claim with no contract rate would hide any underpayment on it
SELECT 'claims_priced', 'error', 'every claim has a contract rate', COUNT(*)
FROM build.fct_claim_reconciliation
WHERE expected_allowed IS NULL

UNION ALL
SELECT 'fact_grain', 'error', 'one fact row per staged claim', ABS(
    (SELECT COUNT(*) FROM build.fct_claim_reconciliation) - (SELECT COUNT(*) FROM staging.claims))

UNION ALL
-- every dollar received must land in the claim fact or the unmatched worklist
SELECT 'payments_tie_out', 'error', 'received = matched + unmatched, to the cent', COUNT(*)
FROM (
    SELECT
        (SELECT SUM(paid_amount) FROM staging.remittances)                         AS received,
        (SELECT SUM(paid_amount) FROM build.fct_claim_reconciliation)              AS matched,
        (SELECT COALESCE(SUM(paid_amount), 0) FROM build.unmatched_remittances)    AS unmatched
) AS t
WHERE ABS(received - matched - unmatched) > 0.01

UNION ALL
SELECT 'dates_in_range', 'error', 'no dates after the as-of date', COUNT(*)
FROM build.fct_claim_reconciliation CROSS JOIN ops.run_config AS cfg
WHERE GREATEST(service_date, submitted_date, COALESCE(last_paid_date, service_date)) > cfg.as_of_date

UNION ALL
SELECT 'unmatched_rate', 'warn', 'unmatched payments under max_unmatched_rate', COUNT(*)
FROM (SELECT 1.0 * (SELECT COUNT(*) FROM build.unmatched_remittances) / (SELECT COUNT(*) FROM staging.remittances) AS rate) AS t
CROSS JOIN ops.run_config AS cfg
WHERE t.rate > cfg.max_unmatched_rate;
GO
