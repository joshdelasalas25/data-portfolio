-- Monthly performance per Meta ad set. Signups and customers are counted by signup month,
-- so each month's spend is matched to the people it brought in.

CREATE OR REPLACE TABLE marts.adset_monthly AS
WITH spend AS (
    SELECT
        date_trunc('month', spend_date)::DATE AS month,
        campaign_name,
        adset_name,
        sum(spend)       AS spend,
        sum(impressions) AS impressions,
        sum(clicks)      AS clicks
    FROM staging.meta_ads
    GROUP BY 1, 2, 3
),
acquired AS (
    SELECT
        signup_month AS month,
        campaign_name,
        adset_name,
        count(*)                                           AS signups,
        count(*) FILTER (WHERE activated_at IS NOT NULL)   AS activated,
        count(*) FILTER (WHERE is_customer)                AS customers
    FROM marts.fct_users
    WHERE channel = 'Meta Ads'
    GROUP BY 1, 2, 3
)
SELECT
    s.month,
    s.campaign_name,
    s.adset_name,
    s.spend,
    s.impressions,
    s.clicks,
    coalesce(a.signups, 0)                                   AS signups,
    coalesce(a.activated, 0)                                 AS activated,
    coalesce(a.customers, 0)                                 AS customers,
    round(s.spend / nullif(s.impressions, 0) * 1000, 2)      AS cpm,
    round(s.clicks / nullif(s.impressions, 0), 4)            AS ctr,
    round(s.spend / nullif(a.signups, 0), 2)                 AS cost_per_signup,
    round(s.spend / nullif(a.customers, 0), 2)               AS cac
FROM spend AS s
LEFT JOIN acquired AS a USING (month, campaign_name, adset_name);

-- Company-level month view for the Power BI overview page.
CREATE OR REPLACE TABLE marts.kpi_monthly AS
WITH months AS (
    SELECT unnest(range(DATE '2025-01-01', DATE '2026-01-01', INTERVAL 1 MONTH))::DATE AS month
)
SELECT
    m.month,
    (SELECT sum(spend) FROM staging.meta_ads WHERE date_trunc('month', spend_date) = m.month)          AS ad_spend,
    (SELECT count(*) FROM marts.fct_users WHERE signup_month = m.month)                                AS signups,
    (SELECT count(*) FROM marts.fct_users WHERE date_trunc('month', subscribed_at) = m.month)          AS new_customers,
    -- subscribers still active on the last day of the month
    (SELECT count(*) FROM staging.subscriptions
      WHERE started_at < m.month + INTERVAL 1 MONTH
        AND (canceled_at IS NULL OR canceled_at >= m.month + INTERVAL 1 MONTH))                         AS active_subscribers,
    (SELECT sum(amount) FROM staging.payments
      WHERE status = 'succeeded' AND date_trunc('month', charged_at) = m.month)                        AS revenue,
    (SELECT sum(cost_usd) FROM staging.ai_usage WHERE date_trunc('month', usage_date) = m.month)       AS ai_cost
FROM months AS m;
