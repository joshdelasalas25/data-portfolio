-- Payments that point at a claim we don't have: usually a keying error on the payer side.
-- Each one needs a person to match it by hand, so it gets its own worklist.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.unmatched_remittances;

SELECT
    r.remit_id,
    r.claim_id AS claim_ref_as_received,
    r.payer_id,
    r.paid_date,
    r.paid_amount,
    r.adj_reason_code
INTO build.unmatched_remittances
FROM staging.remittances AS r
WHERE NOT EXISTS (SELECT 1 FROM staging.claims AS c WHERE c.claim_id = r.claim_id);
GO
