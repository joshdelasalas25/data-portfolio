-- Dimensions for the Power BI star schema. Built in the build schema; publish moves them to marts.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.dim_date, build.dim_payer, build.dim_provider, build.dim_service_center,
    build.dim_procedure, build.dim_adjustment_type;

-- One row per day from the first service date to the as-of date. Mark it as the date table in Power BI.
DECLARE @first date = (SELECT MIN(service_date) FROM staging.transactions);
DECLARE @last  date = (SELECT as_of_date FROM ops.run_config);

SELECT
    d.date,
    YEAR(d.date)                                        AS [year],
    DATEPART(quarter, d.date)                           AS [quarter],
    MONTH(d.date)                                       AS month_number,
    DATENAME(month, d.date)                             AS month_name,
    FORMAT(d.date, 'yyyy-MM')                           AS year_month,
    DATEFROMPARTS(YEAR(d.date), MONTH(d.date), 1)       AS month_start,
    EOMONTH(d.date)                                     AS month_end,
    DATEADD(day, -((DATEPART(weekday, d.date) + @@DATEFIRST - 2) % 7), d.date) AS week_start,   -- Monday
    CAST(CASE WHEN DATEPART(weekday, d.date) IN (1, 7) THEN 1 ELSE 0 END AS bit) AS is_weekend
INTO build.dim_date
FROM (SELECT DATEADD(day, value, @first) AS date
      FROM GENERATE_SERIES(0, DATEDIFF(day, @first, @last))) AS d;

-- Plan grain: the ledger credits each charge to a plan, and contracts are priced per plan.
SELECT plan_code, plan_name, carrier_code, carrier_name, financial_class, timely_filing_days
INTO build.dim_payer FROM staging.payers;

SELECT ROW_NUMBER() OVER (ORDER BY practice_code, provider_name) AS provider_id,
       provider_name, practice_code, specialty
INTO build.dim_provider FROM staging.providers;

SELECT svc_cntr_code, svc_cntr_name, svc_cntr_class, practice_code, practice_name
INTO build.dim_service_center FROM staging.service_centers;

SELECT procedure_code, procedure_desc, procedure_class, charge_per_unit,
       CONCAT(procedure_code, ' ', procedure_desc) AS procedure_label   -- one field for axis labels
INTO build.dim_procedure FROM staging.procedures;

SELECT gl_acct_tag, gl_acct_desc, adjustment_category, resp_party
INTO build.dim_adjustment_type FROM staging.gl_accounts;
GO
