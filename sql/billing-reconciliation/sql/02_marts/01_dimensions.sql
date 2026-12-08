-- Dimensions for the Power BI star schema.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.dim_payer, build.dim_provider, build.dim_date;

SELECT payer_id, payer_name, payer_type INTO build.dim_payer FROM staging.payers;

SELECT provider_id, provider_name, specialty, state INTO build.dim_provider FROM staging.providers;

-- Calendar from the first service date to the as-of date. Power BI marks this as the date table.
WITH days AS (
    SELECT DATEADD(day, s.value, b.first_date) AS d
    FROM (SELECT MIN(c.service_date) AS first_date, MAX(cfg.as_of_date) AS as_of_date
          FROM staging.claims AS c CROSS JOIN ops.run_config AS cfg) AS b
    CROSS APPLY GENERATE_SERIES(0, DATEDIFF(day, b.first_date, b.as_of_date)) AS s
)
SELECT
    CAST(d AS date)                                       AS [date],
    YEAR(d)                                               AS [year],
    DATEPART(quarter, d)                                  AS [quarter],
    MONTH(d)                                              AS month_number,
    LEFT(DATENAME(month, d), 3)                           AS month_name,
    CONVERT(char(7), d, 126)                              AS year_month,       -- yyyy-mm
    DATETRUNC(month, CAST(d AS date))                     AS month_start,
    (DATEPART(weekday, d) + @@DATEFIRST - 2) % 7 + 1      AS iso_weekday,      -- Monday = 1, whatever DATEFIRST is
    CAST(CASE WHEN (DATEPART(weekday, d) + @@DATEFIRST - 2) % 7 + 1 IN (6, 7) THEN 1 ELSE 0 END AS bit) AS is_weekend
INTO build.dim_date
FROM days;
GO
