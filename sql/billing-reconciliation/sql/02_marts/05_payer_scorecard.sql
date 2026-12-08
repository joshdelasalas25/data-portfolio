-- Payer performance, monthly and overall.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.payer_monthly, build.payer_scorecard;

-- Monthly trend by service month, with month-over-month change in collections.
WITH monthly AS (
    SELECT
        payer_id,
        DATETRUNC(month, service_date)                                      AS service_month,
        COUNT(*)                                                            AS claims,
        COUNT(CASE WHEN remit_count > 0 THEN 1 END)                         AS adjudicated_claims,
        COUNT(CASE WHEN reconciliation_status = 'Denied' THEN 1 END)        AS denied_claims,
        COUNT(CASE WHEN reconciliation_status = 'Underpaid' THEN 1 END)     AS underpaid_claims,
        ROUND(SUM(billed_amount), 2)                                        AS billed_amount,
        ROUND(SUM(expected_payer_paid), 2)                                  AS expected_payer_paid,
        ROUND(SUM(paid_amount), 2)                                          AS paid_amount,
        ROUND(SUM(open_balance), 2)                                         AS open_balance,
        ROUND(AVG(1.0 * days_to_first_payment), 1)                          AS avg_days_to_pay   -- 1.0 * avoids integer averaging
    FROM build.fct_claim_reconciliation
    GROUP BY payer_id, DATETRUNC(month, service_date)
)
SELECT
    *,
    -- denial rate over decided claims only; pending claims haven't been decided yet
    ROUND(1.0 * denied_claims / NULLIF(adjudicated_claims, 0), 4)                        AS denial_rate,
    paid_amount - LAG(paid_amount) OVER (PARTITION BY payer_id ORDER BY service_month)   AS paid_change_vs_prior_month
INTO build.payer_monthly
FROM monthly;

-- One row per payer for the whole period, ranked so the worst payers sort to the top.
WITH with_median AS (
    -- PERCENTILE_CONT is a window function in SQL Server, so the median is computed per row, then collapsed
    SELECT
        f.*,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY f.days_to_first_payment) OVER (PARTITION BY f.payer_id)
            AS median_days_to_pay
    FROM build.fct_claim_reconciliation AS f
),
totals AS (
    SELECT
        f.payer_id,
        p.payer_name,
        p.payer_type,
        COUNT(*)                                                          AS claims,
        COUNT(CASE WHEN f.remit_count > 0 THEN 1 END)                     AS adjudicated_claims,
        COUNT(CASE WHEN f.reconciliation_status = 'Denied' THEN 1 END)    AS denied_claims,
        COUNT(CASE WHEN f.reconciliation_status = 'Underpaid' THEN 1 END) AS underpaid_claims,
        ROUND(SUM(f.paid_amount), 2)                                      AS paid_amount,
        ROUND(SUM(f.open_balance), 2)                                     AS open_balance,
        ROUND(SUM(f.credit_balance), 2)                                   AS credit_balance,
        ROUND(SUM(CASE WHEN f.reconciliation_status = 'Underpaid' THEN -f.payment_variance END), 2)
                                                                          AS underpaid_amount,
        ROUND(MAX(f.median_days_to_pay), 1)                               AS median_days_to_pay
    FROM with_median AS f
    JOIN build.dim_payer AS p ON p.payer_id = f.payer_id
    GROUP BY f.payer_id, p.payer_name, p.payer_type
)
SELECT
    *,
    ROUND(1.0 * denied_claims / NULLIF(adjudicated_claims, 0), 4)              AS denial_rate,
    RANK() OVER (ORDER BY 1.0 * denied_claims / NULLIF(adjudicated_claims, 0) DESC) AS denial_rank,
    RANK() OVER (ORDER BY open_balance DESC)                                   AS open_balance_rank
INTO build.payer_scorecard
FROM totals;
GO
