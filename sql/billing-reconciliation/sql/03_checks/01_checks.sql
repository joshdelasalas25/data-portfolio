-- Data checks. Each one counts the rows that break a rule; 0 = pass.
-- 'error' checks stop the run in 02_gate.sql before anything is exported. 'warn' checks only report.

CREATE OR REPLACE TABLE ops.check_results (
    check_name   VARCHAR,
    severity     VARCHAR,
    description  VARCHAR,
    failing_rows BIGINT,
    checked_at   TIMESTAMP DEFAULT current_timestamp
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'reject_rate', 'error', 'no table quarantines more than max_reject_rate of its rows', count(*)
FROM ops.clean_stats
WHERE rows_in > 0 AND rows_rejected / rows_in > getvariable('max_reject_rate')

UNION ALL
SELECT 'claims_unique', 'error', 'claim_id is unique in staging.claims', count(*)
FROM (SELECT claim_id FROM staging.claims GROUP BY claim_id HAVING count(*) > 1)

UNION ALL
SELECT 'remits_unique', 'error', 'remit_id is unique in staging.remittances', count(*)
FROM (SELECT remit_id FROM staging.remittances GROUP BY remit_id HAVING count(*) > 1)

UNION ALL
-- a claim with no contract rate would hide any underpayment on it
SELECT 'claims_priced', 'error', 'every claim has a contract rate', count(*)
FROM marts.fct_claim_reconciliation
WHERE expected_allowed IS NULL

UNION ALL
SELECT 'fact_grain', 'error', 'one fact row per staged claim', abs(
    (SELECT count(*) FROM marts.fct_claim_reconciliation) - (SELECT count(*) FROM staging.claims))

UNION ALL
-- every dollar received must land in the claim fact or the unmatched worklist
SELECT 'payments_tie_out', 'error', 'received = matched + unmatched, to the cent', count(*)
FROM (
    SELECT
        (SELECT sum(paid_amount) FROM staging.remittances)                         AS received,
        (SELECT sum(paid_amount) FROM marts.fct_claim_reconciliation)              AS matched,
        (SELECT coalesce(sum(paid_amount), 0) FROM marts.unmatched_remittances)    AS unmatched
)
WHERE abs(received - matched - unmatched) > 0.01

UNION ALL
SELECT 'dates_in_range', 'error', 'no dates after the as-of date', count(*)
FROM marts.fct_claim_reconciliation
WHERE greatest(service_date, submitted_date, coalesce(last_paid_date, service_date)) > getvariable('as_of_date')

UNION ALL
SELECT 'unmatched_rate', 'warn', 'unmatched payments under max_unmatched_rate', count(*)
FROM (SELECT (SELECT count(*) FROM marts.unmatched_remittances) / (SELECT count(*) FROM staging.remittances) AS rate)
WHERE rate > getvariable('max_unmatched_rate');
