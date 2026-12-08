-- Monthly performance per Meta ad set. Signups and customers are counted by signup month,
-- so each month's spend is matched to the people it brought in.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.adset_monthly, build.kpi_monthly;

WITH spend AS (
    SELECT
        DATETRUNC(month, spend_date) AS [month],
        campaign_name,
        adset_name,
        SUM(spend)       AS spend,
        SUM(impressions) AS impressions,
        SUM(clicks)      AS clicks
    FROM staging.meta_ads
    GROUP BY DATETRUNC(month, spend_date), campaign_name, adset_name
),
acquired AS (
    SELECT
        signup_month AS [month],
        campaign_name,
        adset_name,
        COUNT(*)                                           AS signups,
        COUNT(CASE WHEN activated_at IS NOT NULL THEN 1 END) AS activated,
        COUNT(CASE WHEN is_customer = 1 THEN 1 END)        AS customers
    FROM build.fct_users
    WHERE channel = 'Meta Ads'
    GROUP BY signup_month, campaign_name, adset_name
)
SELECT
    s.[month],
    s.campaign_name,
    s.adset_name,
    s.spend,
    s.impressions,
    s.clicks,
    COALESCE(a.signups, 0)                                              AS signups,
    COALESCE(a.activated, 0)                                            AS activated,
    COALESCE(a.customers, 0)                                            AS customers,
    -- ratios in float: SQL Server's decimal division can drop scale on large sums
    ROUND(CAST(s.spend AS float) / NULLIF(s.impressions, 0) * 1000, 2)  AS cpm,
    ROUND(CAST(s.clicks AS float) / NULLIF(s.impressions, 0), 4)        AS ctr,
    ROUND(CAST(s.spend AS float) / NULLIF(a.signups, 0), 2)             AS cost_per_signup,
    ROUND(CAST(s.spend AS float) / NULLIF(a.customers, 0), 2)           AS cac
INTO build.adset_monthly
FROM spend AS s
LEFT JOIN acquired AS a
    ON  a.[month] = s.[month]
    AND a.campaign_name = s.campaign_name
    AND a.adset_name = s.adset_name;

-- Company-level month view for the Power BI overview page.
WITH months AS (
    SELECT DATEADD(month, value, CAST('2025-01-01' AS date)) AS [month] FROM GENERATE_SERIES(0, 11)
)
SELECT
    m.[month],
    (SELECT SUM(spend) FROM staging.meta_ads WHERE DATETRUNC(month, spend_date) = m.[month])          AS ad_spend,
    (SELECT COUNT(*) FROM build.fct_users WHERE signup_month = m.[month])                              AS signups,
    (SELECT COUNT(*) FROM build.fct_users WHERE DATETRUNC(month, subscribed_at) = m.[month])           AS new_customers,
    -- subscribers still active on the last day of the month
    (SELECT COUNT(*) FROM staging.subscriptions
      WHERE started_at < DATEADD(month, 1, m.[month])
        AND (canceled_at IS NULL OR canceled_at >= DATEADD(month, 1, m.[month])))                      AS active_subscribers,
    (SELECT SUM(amount) FROM staging.payments
      WHERE status = 'succeeded' AND DATETRUNC(month, charged_at) = m.[month])                        AS revenue,
    (SELECT SUM(cost_usd) FROM staging.ai_usage WHERE DATETRUNC(month, usage_date) = m.[month])       AS ai_cost
INTO build.kpi_monthly
FROM months AS m;
GO
