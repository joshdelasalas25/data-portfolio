-- Unit economics per acquisition source: what a customer costs to win and what they earn back.
--   CAC              = (ad spend + AI cost burned by free users who never paid) / customers
--   margin per month = net revenue per paid month - AI cost per paid month
--   monthly churn    = cancellations / paid months observed
--   LTV              = margin per month / monthly churn
--   payback          = CAC / margin per month
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.unit_economics;

WITH spend AS (
    SELECT campaign_name, adset_name, SUM(spend) AS spend
    FROM staging.meta_ads
    GROUP BY campaign_name, adset_name
),
users AS (
    SELECT
        channel,
        campaign_name,
        adset_name,
        COUNT(*)                                                             AS signups,
        COUNT(CASE WHEN is_customer = 1 THEN 1 END)                          AS customers,
        SUM(paid_months)                                                     AS paid_months,
        SUM(net_revenue)                                                     AS net_revenue,
        SUM(CASE WHEN is_customer = 1 THEN ai_cost END)                      AS customer_ai_cost,
        COALESCE(SUM(CASE WHEN is_customer = 0 THEN ai_cost END), 0)         AS free_user_ai_cost,
        COUNT(CASE WHEN is_customer = 1 AND canceled_at IS NOT NULL THEN 1 END) AS cancellations
    FROM build.fct_users
    GROUP BY channel, campaign_name, adset_name
),
segments AS (
    SELECT u.*, COALESCE(s.spend, 0) AS spend
    FROM users AS u
    LEFT JOIN spend AS s ON s.campaign_name = u.campaign_name AND s.adset_name = u.adset_name
),
-- one row per ad set, plus a subtotal for all of Meta Ads and one for each channel
rolled AS (
    SELECT
        channel,
        CASE WHEN GROUPING(adset_name) = 1 THEN CONCAT('All ', channel) ELSE COALESCE(adset_name, channel) END AS segment,
        CAST(GROUPING(adset_name) AS bit) AS is_subtotal,
        SUM(spend)              AS spend,
        SUM(signups)            AS signups,
        SUM(customers)          AS customers,
        SUM(paid_months)        AS paid_months,
        SUM(net_revenue)        AS net_revenue,
        SUM(customer_ai_cost)   AS customer_ai_cost,
        SUM(free_user_ai_cost)  AS free_user_ai_cost,
        SUM(cancellations)      AS cancellations
    FROM segments
    GROUP BY GROUPING SETS ((channel, campaign_name, adset_name), (channel))
),
ratios AS (
    SELECT
        *,
        CAST(spend + free_user_ai_cost AS float) / NULLIF(customers, 0)          AS cac,
        CAST(net_revenue - customer_ai_cost AS float) / NULLIF(paid_months, 0)   AS margin_per_month,
        CAST(cancellations AS float) / NULLIF(paid_months, 0)                    AS monthly_churn
    FROM rolled
    -- Organic has a single segment, so its ad-set row and subtotal are the same; keep one
    WHERE NOT (channel = 'Organic' AND is_subtotal = 1)
)
SELECT
    channel,
    segment,
    is_subtotal,
    ROUND(spend, 2)                                                   AS spend,
    signups,
    customers,
    ROUND(CAST(customers AS float) / signups, 4)                      AS signup_to_paid,
    ROUND(cac, 2)                                                     AS cac,
    ROUND(CAST(customer_ai_cost AS float) / NULLIF(paid_months, 0), 2) AS ai_cost_per_paid_month,
    ROUND(margin_per_month, 2)                                        AS margin_per_month,
    ROUND(monthly_churn, 4)                                           AS monthly_churn,
    ROUND(margin_per_month / NULLIF(monthly_churn, 0), 2)             AS ltv,
    ROUND(margin_per_month / NULLIF(monthly_churn, 0) / NULLIF(cac, 0), 2) AS ltv_to_cac,
    ROUND(cac / NULLIF(margin_per_month, 0), 1)                       AS payback_months
INTO build.unit_economics
FROM ratios;
GO
