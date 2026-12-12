-- Denials export (one row per denied charge line) and the system's month-end A/R report.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #den_checked;

WITH deduped AS (SELECT DISTINCT * FROM raw.charge_denials)
SELECT
    TRY_CAST(dbo.clean_text(d.[Charge SID (Chg Lvl)]) AS bigint)   AS charge_sid,
    dbo.clean_key(d.[Claim Number])                                AS claim_number,
    dbo.parse_date(d.[Chg Date Post])                              AS denial_date,
    dbo.clean_key(d.[Adjustment Reason Cd (Chg Lvl)])              AS reason_code,
    dbo.clean_text(d.[ANSI Denial Cd (Chg Lvl) Desc])              AS reason_desc,
    dbo.clean_text(d.[Denial Group Desc (Chg Lvl)])                AS denial_group,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record,
    CASE
        WHEN TRY_CAST(dbo.clean_text(d.[Charge SID (Chg Lvl)]) AS bigint) IS NULL THEN 'missing Charge SID'
        WHEN dbo.parse_date(d.[Chg Date Post]) IS NULL                          THEN 'unparseable Chg Date Post'
        WHEN NOT EXISTS (SELECT 1 FROM staging.transactions AS t
                         WHERE t.charge_sid = TRY_CAST(dbo.clean_text(d.[Charge SID (Chg Lvl)]) AS bigint))
                                                                                THEN 'denied charge not in ledger'
    END AS reject_reason
INTO #den_checked
FROM deduped AS d;

DROP TABLE IF EXISTS staging.denials;
SELECT charge_sid, claim_number, denial_date, reason_code, reason_desc, denial_group
INTO staging.denials
FROM #den_checked WHERE reject_reason IS NULL;

INSERT INTO ops.rejects
SELECT 'denials', CONCAT(charge_sid, ''), reject_reason, raw_record FROM #den_checked WHERE reject_reason IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'denials', (SELECT COUNT(*) FROM raw.charge_denials),
       (SELECT COUNT(*) FROM raw.charge_denials) - (SELECT COUNT(*) FROM #den_checked),
       (SELECT COUNT(*) FROM #den_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.denials);
GO

-- Month-end aging report, unpivoted to one row per charge, responsibility and bucket.
DROP TABLE IF EXISTS staging.eom_ar;
SELECT
    dbo.clean_key(e.[Practice Code])            AS practice_code,
    TRY_CAST(e.[Charge SID] AS bigint)          AS charge_sid,
    dbo.parse_date(e.[Month End])               AS month_end,
    v.resp_party, v.aging_bucket,
    dbo.parse_money(v.amount)                   AS amount
INTO staging.eom_ar
FROM raw.eom_ar_summary AS e
CROSS APPLY (VALUES
    ('Insurance', '0-30', e.[Ins Resp (0-30)]),   ('Insurance', '31-60', e.[Ins Resp (31-60)]),
    ('Insurance', '61-90', e.[Ins Resp (61-90)]), ('Insurance', '91-120', e.[Ins Resp (91-120)]),
    ('Insurance', 'Over 120', e.[Ins Resp (Over 120)]),
    ('Guarantor', '0-30', e.[Guar Resp (0-30)]),  ('Guarantor', '31-60', e.[Guar Resp (31-60)]),
    ('Guarantor', '61-90', e.[Guar Resp (61-90)]), ('Guarantor', '91-120', e.[Guar Resp (91-120)]),
    ('Guarantor', 'Over 120', e.[Guar Resp (Over 120)]),
    ('Credit', 'Credit', e.[Overpaid & Total UC])
) AS v (resp_party, aging_bucket, amount)
WHERE dbo.parse_money(v.amount) <> 0;
GO
