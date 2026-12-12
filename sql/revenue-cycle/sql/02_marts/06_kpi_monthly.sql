-- Monthly KPIs per practice, the numbers on the executive page. Flows are by post month;
-- A/R measures come from the month-end snapshot.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.kpi_monthly;

WITH months AS (
    SELECT DISTINCT d.month_start, d.month_end, s.practice_code
    FROM build.dim_date AS d CROSS JOIN (SELECT DISTINCT practice_code FROM build.dim_service_center) AS s
),
flows AS (
    SELECT
        DATEFROMPARTS(YEAR(post_date), MONTH(post_date), 1) AS month_start, practice_code,
        SUM(charge_amount)                                                        AS charges,
        SUM(receipt_amount)                                                       AS receipts,
        SUM(CASE WHEN adjustment_category = 'Contractual' THEN adjustment_amount ELSE 0 END) AS contractual_adj,
        SUM(CASE WHEN adjustment_category <> 'Contractual' THEN adjustment_amount ELSE 0 END) AS other_adj,
        SUM(CASE WHEN adjustment_category = 'Denial write-off' THEN adjustment_amount ELSE 0 END) AS denial_writeoff
    FROM build.fct_transactions GROUP BY DATEFROMPARTS(YEAR(post_date), MONTH(post_date), 1), practice_code
),
lag AS (
    SELECT DISTINCT DATEFROMPARTS(YEAR(charge_post_date), MONTH(charge_post_date), 1) AS month_start, practice_code,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY charge_lag_days)
               OVER (PARTITION BY DATEFROMPARTS(YEAR(charge_post_date), MONTH(charge_post_date), 1), practice_code)
               AS median_charge_lag_days
    FROM build.fct_charges WHERE is_voided = 0
),
-- denial rate = denied lines / lines the payer decided on that month (first payment or first denial)
decisions AS (
    SELECT DATEFROMPARTS(YEAR(x.decision_date), MONTH(x.decision_date), 1) AS month_start, x.practice_code,
           COUNT(*) AS adjudicated_lines, SUM(x.was_denied) AS denied_lines
    FROM (SELECT practice_code,
                 COALESCE(first_denial_date, first_ins_payment_date) AS decision_date,
                 CASE WHEN first_denial_date IS NOT NULL THEN 1 ELSE 0 END AS was_denied
          FROM build.fct_charges WHERE COALESCE(first_denial_date, first_ins_payment_date) IS NOT NULL) AS x
    GROUP BY DATEFROMPARTS(YEAR(x.decision_date), MONTH(x.decision_date), 1), x.practice_code
),
ar AS (
    SELECT month_end, practice_code,
           SUM(total_balance)                                                       AS ending_ar,
           SUM(CASE WHEN ins_balance > 0 THEN ins_balance ELSE 0 END)               AS ins_ar,
           SUM(CASE WHEN patient_balance > 0 THEN patient_balance ELSE 0 END)       AS patient_ar,
           SUM(CASE WHEN aging_bucket IN ('91-120', 'Over 120') THEN total_balance ELSE 0 END) AS ar_over_90,
           SUM(CASE WHEN aging_bucket = '61-90' AND ins_balance > 0 THEN ins_balance ELSE 0 END) AS ins_ar_61_90
    FROM build.fct_ar_snapshot GROUP BY month_end, practice_code
)
SELECT
    m.month_start, m.month_end, m.practice_code,
    COALESCE(f.charges, 0) AS charges, COALESCE(f.receipts, 0) AS receipts,
    COALESCE(f.contractual_adj, 0) AS contractual_adj, COALESCE(f.other_adj, 0) AS other_adj,
    COALESCE(f.denial_writeoff, 0) AS denial_writeoff,
    -- share of collectible dollars actually collected (receipts over charges net of contract discounts)
    f.receipts / NULLIF(f.charges - f.contractual_adj, 0)                      AS net_collection_rate,
    l.median_charge_lag_days,
    dc.adjudicated_lines, dc.denied_lines,
    1.0 * dc.denied_lines / NULLIF(dc.adjudicated_lines, 0)                    AS denial_rate,
    a.ending_ar, a.ins_ar, a.patient_ar, a.ar_over_90, a.ins_ar_61_90,
    -- days in A/R = ending A/R / average daily charges over the trailing 3 months
    a.ending_ar / NULLIF(SUM(f.charges) OVER (PARTITION BY m.practice_code ORDER BY m.month_start
                          ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
                  / DATEDIFF(day, DATEADD(month, -3, m.month_end), m.month_end), 0) AS days_in_ar,
    a.ar_over_90 / NULLIF(a.ending_ar, 0)                                      AS pct_ar_over_90,
    a.ins_ar_61_90 / NULLIF(a.ins_ar, 0)                                       AS pct_ins_ar_61_90
INTO build.kpi_monthly
FROM months AS m
LEFT JOIN flows AS f ON f.month_start = m.month_start AND f.practice_code = m.practice_code
LEFT JOIN lag AS l ON l.month_start = m.month_start AND l.practice_code = m.practice_code
LEFT JOIN decisions AS dc ON dc.month_start = m.month_start AND dc.practice_code = m.practice_code
LEFT JOIN ar AS a ON a.month_end = m.month_end AND a.practice_code = m.practice_code;
GO
