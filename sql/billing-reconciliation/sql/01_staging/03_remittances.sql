-- Remittances (payer payment lines). Claim references are hand-keyed on the payer side,
-- so they're normalized before matching. A reference that matches no claim is kept:
-- that's a business finding (marts.unmatched_remittances), not a data error.

CREATE OR REPLACE TEMP TABLE remits_checked AS
WITH deduped AS (
    SELECT DISTINCT * FROM raw.remittances
),
typed AS (
    SELECT
        clean_key(remit_id)                               AS remit_id,
        clean_key(claim_ref)                              AS claim_id,
        clean_key(payer_id)                               AS payer_id,
        parse_date(paid_date)                             AS paid_date,
        parse_money(paid_amount)                          AS paid_amount,
        coalesce(parse_money(patient_resp_amount), 0)     AS patient_resp_amount,
        coalesce(parse_money(contractual_adj_amount), 0)  AS contractual_adj_amount,
        clean_key(adj_reason_code)                        AS adj_reason_code,
        to_json(deduped)::VARCHAR                         AS raw_record
    FROM deduped
)
SELECT
    *,
    CASE
        WHEN remit_id IS NULL                           THEN 'missing remit_id'
        WHEN paid_date IS NULL                          THEN 'unparseable paid_date'
        WHEN paid_amount IS NULL                        THEN 'missing paid_amount'
        WHEN count(*) OVER (PARTITION BY remit_id) > 1  THEN 'remit_id reused with different values'
    END AS reject_reason
FROM typed;

CREATE OR REPLACE TABLE staging.remittances AS
SELECT remit_id, claim_id, payer_id, paid_date, paid_amount, patient_resp_amount, contractual_adj_amount, adj_reason_code
FROM remits_checked
WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'remittances', remit_id, reject_reason, raw_record FROM remits_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT
    'remittances',
    (SELECT count(*) FROM raw.remittances),
    (SELECT count(*) FROM raw.remittances) - (SELECT count(*) FROM (SELECT DISTINCT * FROM raw.remittances)),
    (SELECT count(*) FROM remits_checked WHERE reject_reason IS NOT NULL),
    (SELECT count(*) FROM staging.remittances);
