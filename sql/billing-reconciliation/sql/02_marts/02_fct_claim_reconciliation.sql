-- One row per claim: what we billed, what the contract says we should get, what was paid,
-- and a single reconciliation status. Grain = claim_id (enforced by checks/04).

CREATE OR REPLACE TABLE marts.fct_claim_reconciliation AS
WITH remit_rollup AS (
    SELECT
        claim_id,
        count(*)                                            AS remit_count,
        count(*) FILTER (WHERE paid_amount > 0)             AS positive_payments,
        sum(paid_amount)                                    AS paid_amount,
        -- patient responsibility repeats on duplicate remits, so take it from the first one only
        arg_min(patient_resp_amount, paid_date)             AS patient_resp_amount,
        arg_min(contractual_adj_amount, paid_date)          AS contractual_adj_amount,
        min(paid_date)                                      AS first_paid_date,
        max(paid_date)                                      AS last_paid_date,
        -- denial code only matters when nothing was paid
        arg_min(adj_reason_code, paid_date) FILTER (WHERE paid_amount = 0) AS denial_code
    FROM staging.remittances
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
        coalesce(r.remit_count, 0)                    AS remit_count,
        coalesce(r.positive_payments, 0)              AS positive_payments,
        coalesce(r.paid_amount, 0)                    AS paid_amount,
        r.patient_resp_amount,
        r.contractual_adj_amount,
        r.first_paid_date,
        r.last_paid_date,
        r.denial_code,
        -- the payer owes allowed minus what the patient owes; before a remit we assume no patient share
        round(p.expected_allowed - coalesce(r.patient_resp_amount, 0), 2) AS expected_payer_paid
    FROM priced AS p
    LEFT JOIN remit_rollup AS r USING (claim_id)
)

SELECT
    claim_id,
    provider_id,
    payer_id,
    patient_ref,
    cpt_code,
    units,
    service_date,
    submitted_date,
    first_paid_date,
    last_paid_date,
    billed_amount,
    expected_allowed,
    expected_payer_paid,
    paid_amount,
    patient_resp_amount,
    contractual_adj_amount,
    remit_count,
    denial_code,

    -- Order matters: a duplicate is checked before amounts, because its total is inflated on purpose.
    CASE
        WHEN remit_count = 0                                                    THEN 'Unpaid'
        WHEN positive_payments > 1                                              THEN 'Duplicate payment'
        -- zero paid is only a denial when the payer owed something; a copay can cover a cheap code in full
        WHEN paid_amount = 0 AND expected_payer_paid > getvariable('variance_tolerance') THEN 'Denied'
        WHEN paid_amount < expected_payer_paid - getvariable('variance_tolerance') THEN 'Underpaid'
        WHEN paid_amount > expected_payer_paid + getvariable('variance_tolerance') THEN 'Overpaid'
        ELSE 'Paid as expected'
    END AS reconciliation_status,

    round(paid_amount - expected_payer_paid, 2) AS payment_variance,

    -- Money still owed to the practice: full expected amount if unpaid or denied, the gap if short-paid.
    CASE
        WHEN remit_count = 0 OR paid_amount = 0 THEN greatest(expected_payer_paid, 0)
        WHEN paid_amount < expected_payer_paid - getvariable('variance_tolerance')
            THEN round(expected_payer_paid - paid_amount, 2)
        ELSE 0
    END AS open_balance,

    -- Money to refund or recover: overpayments and second payments.
    CASE
        WHEN positive_payments > 1 OR paid_amount > expected_payer_paid + getvariable('variance_tolerance')
            THEN round(paid_amount - expected_payer_paid, 2)
        ELSE 0
    END AS credit_balance,

    date_diff('day', submitted_date, first_paid_date) AS days_to_first_payment,
    date_diff('day', submitted_date, getvariable('as_of_date')::DATE) AS claim_age_days
FROM joined;
