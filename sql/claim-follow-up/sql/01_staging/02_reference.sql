-- Reference lists: payers, follow-up reason codes (FURC) and service centers.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.payers, staging.furc_codes, staging.service_centers;

SELECT DISTINCT
    dbo.clean_key([Carrier Code])                          AS carrier_code,
    dbo.clean_text([Carrier Name])                         AS carrier_name,
    dbo.clean_key([Plan Code])                             AS plan_code,
    dbo.clean_text([Plan Name])                            AS plan_name,
    dbo.clean_text([Financial Class])                      AS financial_class,
    TRY_CAST(dbo.clean_text([Timely Filing Days]) AS int)  AS timely_filing_days
INTO staging.payers
FROM raw.payers;

-- Fixing action says what moves a claim with this reason: a rebill, an appeal, or only waiting (a note).
SELECT DISTINCT
    dbo.clean_key([FURC Code])       AS furc_code,
    dbo.clean_text([FURC Desc])      AS furc_desc,
    dbo.clean_text([FURC Group])     AS furc_group,
    dbo.clean_text([Fixing Action])  AS fixing_action
INTO staging.furc_codes
FROM raw.furc_codes;

SELECT DISTINCT
    dbo.clean_key([Svc Cntr Code])   AS svc_cntr_code,
    dbo.clean_text([Svc Cntr Name])  AS svc_cntr_name,
    dbo.clean_key([Practice Code])   AS practice_code,
    dbo.clean_text([Practice Name])  AS practice_name
INTO staging.service_centers
FROM raw.service_centers;
GO
