-- Claims: remove re-exported rows, type every column, map payer names, quarantine what can't be used.

CREATE OR REPLACE TEMP TABLE claims_checked AS
WITH deduped AS (
    SELECT DISTINCT * FROM raw.claims          -- exact duplicate rows from re-exports
),
typed AS (
    SELECT
        clean_key(d.claim_id)                        AS claim_id,
        clean_key(d.provider_id)                     AS provider_id,
        a.payer_id,                                  -- NULL when the name isn't in the alias table
        clean_key(d.patient_ref)                     AS patient_ref,
        parse_date(d.service_date)                   AS service_date,
        parse_date(d.submitted_date)                 AS submitted_date,
        clean_key(d.cpt_code)                        AS cpt_code,
        try_cast(clean_text(d.units) AS INTEGER)     AS units,
        parse_money(d.billed_amount)                 AS billed_amount,
        to_json(d)::VARCHAR                          AS raw_record
    FROM deduped AS d
    LEFT JOIN (SELECT DISTINCT lookup_key(alias) AS k, payer_id FROM raw.payer_aliases) AS a
        ON a.k = lookup_key(d.payer_name)
)
SELECT
    *,
    -- First rule that fails wins, so each rejected row carries one clear reason.
    CASE
        WHEN claim_id IS NULL                          THEN 'missing claim_id'
        WHEN payer_id IS NULL                          THEN 'payer name not in payer_aliases'
        WHEN service_date IS NULL                      THEN 'unparseable service_date'
        WHEN submitted_date IS NULL                    THEN 'unparseable submitted_date'
        WHEN units IS NULL OR units <= 0               THEN 'invalid units'
        WHEN billed_amount IS NULL                     THEN 'missing billed_amount'
        -- same id, different content: can't tell which version is right
        WHEN count(*) OVER (PARTITION BY claim_id) > 1 THEN 'claim_id reused with different values'
    END AS reject_reason
FROM typed;

CREATE OR REPLACE TABLE staging.claims AS
SELECT claim_id, provider_id, payer_id, patient_ref, service_date, submitted_date, cpt_code, units, billed_amount
FROM claims_checked
WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'claims', claim_id, reject_reason, raw_record FROM claims_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT
    'claims',
    (SELECT count(*) FROM raw.claims),
    (SELECT count(*) FROM raw.claims) - (SELECT count(*) FROM (SELECT DISTINCT * FROM raw.claims)),
    (SELECT count(*) FROM claims_checked WHERE reject_reason IS NOT NULL),
    (SELECT count(*) FROM staging.claims);
