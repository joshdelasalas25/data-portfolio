-- Remittances (payer payment lines). Claim references are hand-keyed on the payer side,
-- so they're normalized before matching. A reference that matches no claim is kept:
-- that's a business finding (marts.unmatched_remittances), not a data error.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #remits_checked;

WITH deduped AS (
    SELECT DISTINCT * FROM raw.remittances
),
typed AS (
    SELECT
        dbo.clean_key(d.remit_id)                                AS remit_id,
        dbo.clean_key(d.claim_ref)                               AS claim_id,
        dbo.clean_key(d.payer_id)                                AS payer_id,
        dbo.parse_date(d.paid_date)                              AS paid_date,
        dbo.parse_money(d.paid_amount)                           AS paid_amount,
        COALESCE(dbo.parse_money(d.patient_resp_amount), 0)      AS patient_resp_amount,
        COALESCE(dbo.parse_money(d.contractual_adj_amount), 0)   AS contractual_adj_amount,
        dbo.clean_key(d.adj_reason_code)                         AS adj_reason_code,
        -- FOR JSON escapes '/' as '\/'; undo it so dates read normally
        REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
    FROM deduped AS d
)
SELECT
    *,
    CASE
        WHEN remit_id IS NULL                           THEN 'missing remit_id'
        WHEN paid_date IS NULL                          THEN 'unparseable paid_date'
        WHEN paid_amount IS NULL                        THEN 'missing paid_amount'
        WHEN COUNT(*) OVER (PARTITION BY remit_id) > 1  THEN 'remit_id reused with different values'
    END AS reject_reason
INTO #remits_checked
FROM typed;

DROP TABLE IF EXISTS staging.remittances;
SELECT remit_id, claim_id, payer_id, paid_date, paid_amount, patient_resp_amount, contractual_adj_amount, adj_reason_code
INTO staging.remittances
FROM #remits_checked
WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'remittances', remit_id, reject_reason, raw_record FROM #remits_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT
    'remittances',
    (SELECT COUNT(*) FROM raw.remittances),
    (SELECT COUNT(*) FROM raw.remittances) - (SELECT COUNT(*) FROM (SELECT DISTINCT * FROM raw.remittances) AS d),
    (SELECT COUNT(*) FROM #remits_checked WHERE reject_reason IS NOT NULL),
    (SELECT COUNT(*) FROM staging.remittances);
GO
