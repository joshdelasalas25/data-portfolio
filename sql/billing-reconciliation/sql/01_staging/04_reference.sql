-- Small, trusted reference tables: type them and move on.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.fee_schedule, staging.payers, staging.providers;

SELECT
    dbo.clean_key(payer_id)          AS payer_id,
    dbo.clean_key(cpt_code)          AS cpt_code,
    dbo.parse_money(allowed_amount)  AS allowed_amount,   -- contracted rate per unit
    dbo.parse_date(effective_from)   AS effective_from
INTO staging.fee_schedule
FROM raw.fee_schedule;

SELECT dbo.clean_key(payer_id) AS payer_id, dbo.clean_text(payer_name) AS payer_name, dbo.clean_text(payer_type) AS payer_type
INTO staging.payers
FROM raw.payers;

SELECT
    dbo.clean_key(p.provider_id)               AS provider_id,
    -- master file has some names in caps: title-case word by word, keeping word order
    (SELECT STRING_AGG(UPPER(LEFT(w.value, 1)) + SUBSTRING(w.value, 2, 400), ' ') WITHIN GROUP (ORDER BY w.ordinal)
     FROM STRING_SPLIT(LOWER(dbo.clean_text(p.provider_name)), ' ', 1) AS w)
                                               AS provider_name,
    dbo.clean_text(p.specialty)                AS specialty,
    dbo.clean_key(p.state)                     AS state
INTO staging.providers
FROM raw.providers AS p;

INSERT INTO ops.clean_stats
SELECT 'fee_schedule', COUNT(*), 0, 0, COUNT(*) FROM staging.fee_schedule
UNION ALL SELECT 'payers', COUNT(*), 0, 0, COUNT(*) FROM staging.payers
UNION ALL SELECT 'providers', COUNT(*), 0, 0, COUNT(*) FROM staging.providers;
GO
