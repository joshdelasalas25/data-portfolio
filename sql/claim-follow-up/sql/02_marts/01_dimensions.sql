-- Dimensions Power BI filters on: staff, payers, follow-up reasons, service centers and dates.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.dim_user, build.dim_payer, build.dim_furc, build.dim_service_center, build.dim_date;

-- One row per person. The display name is the spelling they most often appear under, so
-- ' brianna holt ' and 'BRIANNA HOLT' both report as 'Brianna Holt'.
WITH spellings AS (
    SELECT user_key, user_name_raw, 'Claims' AS team, act_at AS seen_at FROM staging.claim_activity
    UNION ALL
    SELECT user_key, user_name_raw, 'Patient collections', date_executed FROM staging.guarantor_activity
    UNION ALL
    SELECT agent_key, agent_name_raw, 'Patient collections', date_in FROM staging.guarantor_accounts
),
ranked AS (
    SELECT user_key, user_name_raw,
           ROW_NUMBER() OVER (PARTITION BY user_key ORDER BY COUNT(*) DESC, user_name_raw) AS rn
    FROM spellings GROUP BY user_key, user_name_raw
)
SELECT r.user_key,
       r.user_name_raw                                       AS user_name,
       (SELECT MIN(team) FROM spellings AS s WHERE s.user_key = r.user_key) AS team,
       (SELECT CAST(MIN(seen_at) AS date) FROM spellings AS s WHERE s.user_key = r.user_key) AS first_seen
INTO build.dim_user
FROM ranked AS r
WHERE r.rn = 1;

SELECT carrier_code, carrier_name, plan_code, plan_name, financial_class, timely_filing_days
INTO build.dim_payer
FROM staging.payers;

SELECT furc_code, furc_desc, furc_group, fixing_action
INTO build.dim_furc
FROM staging.furc_codes;

SELECT svc_cntr_code, svc_cntr_name, practice_code, practice_name
INTO build.dim_service_center
FROM staging.service_centers;

-- Calendar for every date in the exports. Week starts Monday, like the team's weekly review.
DECLARE @first date = (SELECT MIN(d) FROM (SELECT MIN(service_date) AS d FROM staging.claims
                                           UNION ALL SELECT MIN(date_in) FROM staging.guarantor_accounts) AS x);
DECLARE @last date = (SELECT as_of_date FROM ops.run_config);
WITH n AS (
    SELECT TOP (DATEDIFF(day, @first, @last) + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
    FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b
)
SELECT
    d.date_key,
    DATEFROMPARTS(YEAR(d.date_key), MONTH(d.date_key), 1)        AS month_start,
    CONCAT(YEAR(d.date_key), ' Q', DATEPART(quarter, d.date_key)) AS quarter_label,
    DATEADD(day, -((DATEPART(weekday, d.date_key) + @@DATEFIRST - 2) % 7), d.date_key) AS week_start,
    CASE WHEN (DATEPART(weekday, d.date_key) + @@DATEFIRST - 2) % 7 < 5 THEN 1 ELSE 0 END AS is_weekday
INTO build.dim_date
FROM n CROSS APPLY (SELECT DATEADD(day, n.i, @first) AS date_key) AS d;
GO
