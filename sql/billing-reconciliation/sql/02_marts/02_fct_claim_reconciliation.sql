-- One row per claim: what we billed, what the contract says we should get, what was paid,
-- and a single reconciliation status. Grain = claim_id (enforced by the fact_grain check).
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_claim_reconciliation;

WITH ordered AS (
    SELECT
        r.*,
        ROW_NUMBER() OVER (PARTITION BY claim_id ORDER BY paid_date, remit_id) AS nth_remit,
        -- numbered separately for zero-paid lines, so the first denial code can be picked out
        ROW_NUMBER() OVER (PARTITION BY claim_id, CASE WHEN paid_amount = 0 THEN 0 ELSE 1 END
                           ORDER BY paid_date, remit_id)                        AS nth_of_kind
    FROM staging.remittances AS r
),

remit_rollup AS (
    SELECT
        claim_id,
        COUNT(*)                                                         AS remit_count,
        COUNT(CASE WHEN paid_amount > 0 THEN 1 END)                      AS positive_payments,
        SUM(paid_amount)                                                 AS paid_amount,
        -- patient responsibility repeats on duplicate remits, so take it from the first one only
        MAX(CASE WHEN nth_remit = 1 THEN patient_resp_amount END)        AS patient_resp_amount,
        MAX(CASE WHEN nth_remit = 1 THEN contractual_adj_amount END)     AS contractual_adj_amount,
        MIN(paid_date)                                                   AS first_paid_date,
        MAX(paid_date)                                                   AS last_paid_date,
        -- denial code only matters when nothing was paid
        MAX(CASE WHEN paid_amount = 0 AND nth_of_kind = 1 THEN adj_reason_code END) AS denial_code
    FROM ordered
    GROUP BY claim_id
),

priced AS (
    SELECT
        c.*,
        f.allowed_amount * c.units AS expected_allowed
    FROM staging.claims AS c
    LEFT JOIN staging.fee_schedule AS f
        ON  f.payer_id = c.payer_id
        AND f.cpt_code = c.cpt_code
        AND c.service_date >= f.effective_from  -- rate in effect on the date of service
),

joined AS (
    SELECT
        p.*,
        COALESCE(r.remit_count, 0)                    AS remit_count,
        COALESCE(r.positive_payments, 0)              AS positive_payments,
        COALESCE(r.paid_amount, 0)                    AS paid_amount,
        r.patient_resp_amount,
        r.contractual_adj_amount,
        r.first_paid_date,
        r.last_paid_date,
        r.denial_code,
        -- the payer owes allowed minus what the patient owes; before a remit we assume no patient share
        ROUND(p.expected_allowed - COALESCE(r.patient_resp_amount, 0), 2) AS expected_payer_paid
    FROM priced AS p
    LEFT JOIN remit_rollup AS r ON r.claim_id = p.claim_id
)

SELECT
    j.claim_id,
    j.provider_id,
    j.payer_id,
    j.patient_ref,
    j.cpt_code,
    j.units,
    j.service_date,
    j.submitted_date,
    j.first_paid_date,
    j.last_paid_date,
    j.billed_amount,
    j.expected_allowed,
    j.expected_payer_paid,
    j.paid_amount,
    j.patient_resp_amount,
    j.contractual_adj_amount,
    j.remit_count,
    j.denial_code,

    -- Order matters: a duplicate is checked before amounts, because its total is inflated on purpose.
    CASE
        WHEN j.remit_count = 0                                                  THEN 'Unpaid'
        WHEN j.positive_payments > 1                                            THEN 'Duplicate payment'
        -- zero paid is only a denial when the payer owed something; a copay can cover a cheap code in full
        WHEN j.paid_amount = 0 AND j.expected_payer_paid > cfg.variance_tolerance THEN 'Denied'
        WHEN j.paid_amount < j.expected_payer_paid - cfg.variance_tolerance     THEN 'Underpaid'
        WHEN j.paid_amount > j.expected_payer_paid + cfg.variance_tolerance     THEN 'Overpaid'
        ELSE 'Paid as expected'
    END AS reconciliation_status,

    ROUND(j.paid_amount - j.expected_payer_paid, 2) AS payment_variance,

    -- Money still owed to the practice: full expected amount if unpaid or denied, the gap if short-paid.
    CASE
        WHEN j.remit_count = 0 OR j.paid_amount = 0 THEN GREATEST(j.expected_payer_paid, 0)
        WHEN j.paid_amount < j.expected_payer_paid - cfg.variance_tolerance
            THEN ROUND(j.expected_payer_paid - j.paid_amount, 2)
        ELSE 0
    END AS open_balance,

    -- Money to refund or recover: overpayments and second payments.
    CASE
        WHEN j.positive_payments > 1 OR j.paid_amount > j.expected_payer_paid + cfg.variance_tolerance
            THEN ROUND(j.paid_amount - j.expected_payer_paid, 2)
        ELSE 0
    END AS credit_balance,

    DATEDIFF(day, j.submitted_date, j.first_paid_date) AS days_to_first_payment,
    DATEDIFF(day, j.submitted_date, cfg.as_of_date)    AS claim_age_days
INTO build.fct_claim_reconciliation
FROM joined AS j
CROSS JOIN ops.run_config AS cfg;
GO
