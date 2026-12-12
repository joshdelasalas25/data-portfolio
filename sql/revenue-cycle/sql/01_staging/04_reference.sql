-- Masters: payers and plans, providers, service centers, procedures, contract fee schedule, GL adjustment codes.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.payers, staging.providers, staging.service_centers, staging.procedures,
    staging.fee_schedule, staging.gl_accounts;

SELECT DISTINCT
    dbo.clean_key([Plan Code]) AS plan_code, dbo.clean_text([Plan Name]) AS plan_name,
    dbo.clean_key([Carrier Code]) AS carrier_code, dbo.clean_text([Carrier Name]) AS carrier_name,
    dbo.clean_text([Financial Class]) AS financial_class,
    TRY_CAST([Timely Filing Days] AS int) AS timely_filing_days
INTO staging.payers FROM raw.payers;

SELECT DISTINCT dbo.clean_key([Practice Code]) AS practice_code, dbo.clean_text([Credited Prov Name]) AS provider_name,
       dbo.clean_text([Specialty]) AS specialty
INTO staging.providers FROM raw.providers;

SELECT DISTINCT dbo.clean_key([Svc Cntr Code]) AS svc_cntr_code, dbo.clean_text([Svc Cntr Name]) AS svc_cntr_name,
       dbo.clean_text([Svc Cntr Class]) AS svc_cntr_class, dbo.clean_key([Practice Code]) AS practice_code,
       dbo.clean_text([Practice Name]) AS practice_name
INTO staging.service_centers FROM raw.service_centers;

SELECT DISTINCT dbo.clean_key([Procedure Code]) AS procedure_code, dbo.clean_text([Procedure Desc]) AS procedure_desc,
       dbo.clean_text([Procedure Class Desc]) AS procedure_class, dbo.parse_money([Charge Per Unit]) AS charge_per_unit
INTO staging.procedures FROM raw.procedures;

SELECT DISTINCT dbo.clean_key([Plan Code]) AS plan_code, dbo.clean_key([Procedure Code]) AS procedure_code,
       dbo.parse_money([Contract Allowed Per Unit]) AS allowed_per_unit, dbo.parse_date([Effective From]) AS effective_from
INTO staging.fee_schedule FROM raw.fee_schedule;

SELECT DISTINCT dbo.clean_key([GL Acct Tag]) AS gl_acct_tag, dbo.clean_text([GL Acct Tag Desc]) AS gl_acct_desc,
       dbo.clean_text([Adjustment Category]) AS adjustment_category, dbo.clean_text([Resp Party Type]) AS resp_party
INTO staging.gl_accounts FROM raw.gl_accounts;
GO
