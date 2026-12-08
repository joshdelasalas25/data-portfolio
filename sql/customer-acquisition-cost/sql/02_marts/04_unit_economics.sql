-- Unit economics per acquisition source: what a customer costs to win and what they earn back.
--   CAC              = (ad spend + AI cost burned by free users who never paid) / customers
--   margin per month = net revenue per paid month - AI cost per paid month
--   monthly churn    = cancellations / paid months observed
--   LTV              = margin per month / monthly churn
--   payback          = CAC / margin per month

CREATE OR REPLACE TABLE marts.unit_economics AS
WITH spend AS (
    SELECT campaign_name, adset_name, sum(spend) AS spend
    FROM staging.meta_ads
    GROUP BY 1, 2
),
users AS (
    SELECT
        channel,
        campaign_name,
        adset_name,
        count(*)                                                         AS signups,
        count(*) FILTER (WHERE is_customer)                              AS customers,
        sum(paid_months)                                                 AS paid_months,
        sum(net_revenue)                                                 AS net_revenue,
        sum(ai_cost) FILTER (WHERE is_customer)                          AS customer_ai_cost,
        coalesce(sum(ai_cost) FILTER (WHERE NOT is_customer), 0)         AS free_user_ai_cost,
        count(*) FILTER (WHERE is_customer AND canceled_at IS NOT NULL)  AS cancellations
    FROM marts.fct_users
    GROUP BY 1, 2, 3
),
segments AS (
    SELECT u.*, coalesce(s.spend, 0) AS spend
    FROM users AS u
    LEFT JOIN spend AS s USING (campaign_name, adset_name)
),
-- one row per ad set, plus a subtotal for all of Meta Ads and one for each channel
rolled AS (
    SELECT
        channel,
        CASE WHEN grouping(adset_name) = 1 THEN 'All ' || channel ELSE coalesce(adset_name, channel) END AS segment,
        grouping(adset_name) = 1                   AS is_subtotal,
        sum(spend)              AS spend,
        sum(signups)            AS signups,
        sum(customers)          AS customers,
        sum(paid_months)        AS paid_months,
        sum(net_revenue)        AS net_revenue,
        sum(customer_ai_cost)   AS customer_ai_cost,
        sum(free_user_ai_cost)  AS free_user_ai_cost,
        sum(cancellations)      AS cancellations
    FROM segments
    GROUP BY GROUPING SETS ((channel, campaign_name, adset_name), (channel))
),
ratios AS (
    SELECT
        *,
        (spend + free_user_ai_cost) / nullif(customers, 0)                AS cac,
        (net_revenue - customer_ai_cost) / nullif(paid_months, 0)          AS margin_per_month,
        cancellations / nullif(paid_months, 0)                             AS monthly_churn
    FROM rolled
    -- Organic has a single segment, so its ad-set row and subtotal are the same; keep one
    WHERE NOT (channel = 'Organic' AND is_subtotal)
)
SELECT
    channel,
    segment,
    is_subtotal,
    round(spend, 2)                                       AS spend,
    signups,
    customers,
    round(customers / signups, 4)                         AS signup_to_paid,
    round(cac, 2)                                         AS cac,
    round(customer_ai_cost / nullif(paid_months, 0), 2)   AS ai_cost_per_paid_month,
    round(margin_per_month, 2)                            AS margin_per_month,
    round(monthly_churn, 4)                               AS monthly_churn,
    round(margin_per_month / nullif(monthly_churn, 0), 2) AS ltv,
    round(margin_per_month / nullif(monthly_churn, 0) / nullif(cac, 0), 2) AS ltv_to_cac,
    round(cac / nullif(margin_per_month, 0), 1)           AS payback_months
FROM ratios;
