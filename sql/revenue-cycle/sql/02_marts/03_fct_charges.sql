-- Charge fact: one row per charge line with everything that happened to it. Feeds reimbursement
-- (paid vs contract), A/R by responsibility, and drill-through detail on every page.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_charges;

WITH ledger AS (
    SELECT
        charge_sid,
        SUM(charge_amount)                                                             AS net_charge,
        SUM(CASE WHEN record_type = 'Payment' AND resp_party = 'Insurance' THEN receipt_amount END) AS ins_paid,
        SUM(CASE WHEN record_type = 'Payment' AND resp_party = 'Guarantor' THEN receipt_amount END) AS patient_paid,
        SUM(CASE WHEN adjustment_category = 'Contractual'       THEN adjustment_amount END) AS contractual_adj,
        SUM(CASE WHEN adjustment_category = 'Denial write-off'  THEN adjustment_amount END) AS denial_writeoff,
        SUM(CASE WHEN adjustment_category = 'Bad debt'          THEN adjustment_amount END) AS bad_debt,
        SUM(CASE WHEN adjustment_category = 'Small balance'     THEN adjustment_amount END) AS small_balance_writeoff,
        SUM(CASE WHEN adjustment_category = 'Self-pay discount' THEN adjustment_amount END) AS self_pay_discount,
        SUM(CASE WHEN adjustment_category = 'Administrative'    THEN adjustment_amount END) AS admin_adj,
        SUM(CASE WHEN record_type = 'Adjustment' AND resp_party = 'Insurance' THEN adjustment_amount END) AS ins_adj,
        SUM(CASE WHEN record_type = 'Adjustment' AND resp_party = 'Guarantor' THEN adjustment_amount END) AS guar_adj,
        SUM(pat_resp_amount)                                                          AS patient_resp,
        MAX(amt_approved)                                                             AS payer_approved,
        MIN(CASE WHEN record_type = 'Charge' THEN post_date END)                      AS charge_post_date,
        MIN(CASE WHEN record_type = 'Payment' AND resp_party = 'Insurance' THEN post_date END) AS first_ins_payment_date,
        MAX(CASE WHEN record_type = 'Payment' THEN post_date END)                     AS last_payment_date,
        COUNT(CASE WHEN record_type = 'Payment' AND resp_party = 'Insurance' THEN 1 END) AS ins_payment_count
    FROM build.fct_transactions
    GROUP BY charge_sid
),
first_row AS (   -- descriptive attributes come from the charge row itself
    SELECT *, ROW_NUMBER() OVER (PARTITION BY charge_sid ORDER BY activity_cnt) AS rn
    FROM build.fct_transactions WHERE record_type = 'Charge'
),
denied AS (
    SELECT charge_sid, COUNT(*) AS denial_count,
           MAX(reason_code) AS last_reason_code, MIN(denial_date) AS first_denial_date
    FROM staging.denials GROUP BY charge_sid
)
SELECT
    f.charge_sid,
    f.practice_code,
    f.svc_cntr_code,
    f.provider_id,
    f.plan_code,
    f.procedure_code,
    f.modifier,
    f.units,
    f.service_date,
    l.charge_post_date,
    DATEDIFF(day, f.service_date, l.charge_post_date)                        AS charge_lag_days,
    f.charge_amount                                                          AS gross_charge,
    l.net_charge,
    CAST(CASE WHEN l.net_charge = 0 THEN 1 ELSE 0 END AS bit)                AS is_voided,
    COALESCE(l.ins_paid, 0)                                                  AS ins_paid,
    COALESCE(l.patient_paid, 0)                                              AS patient_paid,
    COALESCE(l.contractual_adj, 0)                                           AS contractual_adj,
    COALESCE(l.denial_writeoff, 0)                                           AS denial_writeoff,
    COALESCE(l.bad_debt, 0)                                                  AS bad_debt,
    COALESCE(l.small_balance_writeoff, 0)                                    AS small_balance_writeoff,
    COALESCE(l.self_pay_discount, 0)                                         AS self_pay_discount,
    COALESCE(l.admin_adj, 0)                                                 AS admin_adj,
    -- balance and who owes it: the patient owes what the payer assigned (all of it for self-pay)
    l.net_charge - COALESCE(l.ins_paid, 0) - COALESCE(l.patient_paid, 0)
        - COALESCE(l.ins_adj, 0) - COALESCE(l.guar_adj, 0)                   AS balance,
    r.patient_assigned - COALESCE(l.patient_paid, 0) - COALESCE(l.guar_adj, 0) AS patient_balance,
    l.net_charge - r.patient_assigned - COALESCE(l.ins_paid, 0) - COALESCE(l.ins_adj, 0) AS ins_balance,
    -- contract check: what the plan's fee schedule says insurance should have paid
    fs.allowed_per_unit * f.units                                            AS contract_allowed,
    l.payer_approved,
    CASE WHEN l.first_ins_payment_date IS NOT NULL
         THEN fs.allowed_per_unit * f.units - COALESCE(l.patient_resp, 0) END AS expected_ins_paid,
    CASE WHEN l.first_ins_payment_date IS NOT NULL
         THEN COALESCE(l.ins_paid, 0) - (fs.allowed_per_unit * f.units - COALESCE(l.patient_resp, 0)) END AS ins_paid_variance,
    l.first_ins_payment_date,
    DATEDIFF(day, l.charge_post_date, l.first_ins_payment_date)              AS days_to_ins_payment,
    l.last_payment_date,
    l.ins_payment_count,
    COALESCE(d.denial_count, 0)                                              AS denial_count,
    d.first_denial_date,
    d.last_reason_code
INTO build.fct_charges
FROM first_row AS f
JOIN ledger AS l ON l.charge_sid = f.charge_sid
JOIN build.dim_payer AS py ON py.plan_code = f.plan_code
LEFT JOIN staging.fee_schedule AS fs ON fs.plan_code = f.plan_code AND fs.procedure_code = f.procedure_code
LEFT JOIN denied AS d ON d.charge_sid = f.charge_sid
CROSS APPLY (SELECT CASE WHEN py.financial_class = 'Self-pay' THEN l.net_charge
                         ELSE COALESCE(l.patient_resp, 0) END AS patient_assigned) AS r
WHERE f.rn = 1;

CREATE UNIQUE CLUSTERED INDEX ix_fct_charges ON build.fct_charges (charge_sid);
GO
