-- Claims: remove re-exported rows, type every column, map payer names, quarantine what can't be used.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #claims_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.claims          -- exact duplicate rows from re-exports
),
aliases AS (
    SELECT DISTINCT dbo.lookup_key(alias) AS k, payer_id FROM raw.payer_aliases
),
typed AS (
    SELECT
        dbo.clean_key(d.claim_id)                        AS claim_id,
        dbo.clean_key(d.provider_id)                     AS provider_id,
        a.payer_id,                                      -- NULL when the name isn't in the alias table
        dbo.clean_key(d.patient_ref)                     AS patient_ref,
        dbo.parse_date(d.service_date)                   AS service_date,
        dbo.parse_date(d.submitted_date)                 AS submitted_date,
        dbo.clean_key(d.cpt_code)                        AS cpt_code,
        TRY_CAST(dbo.clean_text(d.units) AS int)         AS units,
        dbo.parse_money(d.billed_amount)                 AS billed_amount,
        -- FOR JSON escapes '/' as '\/'; undo it so dates read normally
        REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
    FROM deduped AS d
    LEFT JOIN aliases AS a ON a.k = dbo.lookup_key(d.payer_name)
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
        WHEN COUNT(*) OVER (PARTITION BY claim_id) > 1 THEN 'claim_id reused with different values'
    END AS reject_reason
INTO #claims_checked
FROM typed;

DROP TABLE IF EXISTS staging.claims;
SELECT claim_id, provider_id, payer_id, patient_ref, service_date, submitted_date, cpt_code, units, billed_amount
INTO staging.claims
FROM #claims_checked
WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'claims', claim_id, reject_reason, raw_record FROM #claims_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT
    'claims',
    (SELECT COUNT(*) FROM raw.claims),
    (SELECT COUNT(*) FROM raw.claims) - (SELECT COUNT(*) FROM (SELECT DISTINCT * FROM raw.claims) AS d),
    (SELECT COUNT(*) FROM #claims_checked WHERE reject_reason IS NOT NULL),
    (SELECT COUNT(*) FROM staging.claims);
GO
