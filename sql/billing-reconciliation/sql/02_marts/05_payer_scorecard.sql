-- Payer performance, monthly and overall.

-- Monthly trend by service month, with month-over-month change in collections.
CREATE OR REPLACE TABLE marts.payer_monthly AS
WITH monthly AS (
    SELECT
        payer_id,
        date_trunc('month', service_date)::DATE                       AS service_month,
        count(*)                                                      AS claims,
        count(*) FILTER (WHERE remit_count > 0)                       AS adjudicated_claims,
        count(*) FILTER (WHERE reconciliation_status = 'Denied')      AS denied_claims,
        count(*) FILTER (WHERE reconciliation_status = 'Underpaid')   AS underpaid_claims,
        round(sum(billed_amount), 2)                                  AS billed_amount,
        round(sum(expected_payer_paid), 2)                            AS expected_payer_paid,
        round(sum(paid_amount), 2)                                    AS paid_amount,
        round(sum(open_balance), 2)                                   AS open_balance,
        round(avg(days_to_first_payment), 1)                          AS avg_days_to_pay
    FROM marts.fct_claim_reconciliation
    GROUP BY payer_id, date_trunc('month', service_date)
)
SELECT
    *,
    -- denial rate over decided claims only; pending claims haven't been decided yet
    round(denied_claims / nullif(adjudicated_claims, 0), 4)                      AS denial_rate,
    paid_amount - lag(paid_amount) OVER (PARTITION BY payer_id ORDER BY service_month) AS paid_change_vs_prior_month
FROM monthly;

-- One row per payer for the whole period, ranked so the worst payers sort to the top.
CREATE OR REPLACE TABLE marts.payer_scorecard AS
WITH totals AS (
    SELECT
        f.payer_id,
        p.payer_name,
        p.payer_type,
        count(*)                                                         AS claims,
        count(*) FILTER (WHERE f.remit_count > 0)                        AS adjudicated_claims,
        count(*) FILTER (WHERE f.reconciliation_status = 'Denied')       AS denied_claims,
        count(*) FILTER (WHERE f.reconciliation_status = 'Underpaid')    AS underpaid_claims,
        round(sum(f.paid_amount), 2)                                     AS paid_amount,
        round(sum(f.open_balance), 2)                                    AS open_balance,
        round(sum(f.credit_balance), 2)                                  AS credit_balance,
        round(sum(CASE WHEN f.reconciliation_status = 'Underpaid' THEN -f.payment_variance END), 2)
                                                                         AS underpaid_amount,
        round(median(f.days_to_first_payment), 1)                        AS median_days_to_pay
    FROM marts.fct_claim_reconciliation AS f
    JOIN marts.dim_payer AS p USING (payer_id)
    GROUP BY f.payer_id, p.payer_name, p.payer_type
)
SELECT
    *,
    round(denied_claims / nullif(adjudicated_claims, 0), 4)              AS denial_rate,
    rank() OVER (ORDER BY denied_claims / nullif(adjudicated_claims, 0) DESC) AS denial_rank,
    rank() OVER (ORDER BY open_balance DESC)                             AS open_balance_rank
FROM totals;
