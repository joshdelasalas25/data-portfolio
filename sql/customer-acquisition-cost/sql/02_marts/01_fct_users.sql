-- One row per user: where they came from, how far they got, what they paid and what they cost.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_users;

WITH milestones AS (
    SELECT
        user_id,
        MIN(CASE WHEN event_name = 'first_video_created' THEN event_ts END) AS activated_at,
        MIN(CASE WHEN event_name = 'checkout_completed'  THEN event_ts END) AS checkout_at
    FROM staging.events
    GROUP BY user_id
),
revenue AS (
    SELECT user_id, COUNT(*) AS paid_months, SUM(amount) AS revenue
    FROM staging.payments
    WHERE status = 'succeeded'
    GROUP BY user_id
),
ai AS (
    SELECT user_id, SUM(generations) AS generations, SUM(cost_usd) AS ai_cost
    FROM staging.ai_usage
    GROUP BY user_id
)
SELECT
    u.user_id,
    u.channel,
    u.campaign_name,
    u.adset_name,
    u.country,
    u.signup_ts,
    CAST(DATETRUNC(month, u.signup_ts) AS date)                       AS signup_month,
    m.activated_at,
    s.started_at                                                      AS subscribed_at,
    s.[plan],
    s.monthly_price,
    s.canceled_at,
    CAST(IIF(s.subscription_id IS NOT NULL, 1, 0) AS bit)                            AS is_customer,
    CAST(IIF(s.subscription_id IS NOT NULL AND s.canceled_at IS NULL, 1, 0) AS bit)  AS is_active,
    COALESCE(r.paid_months, 0)                                        AS paid_months,
    COALESCE(r.revenue, 0)                                            AS revenue,
    ROUND(COALESCE(r.revenue, 0) * (1 - cfg.payment_fee_pct), 2)      AS net_revenue,
    COALESCE(a.generations, 0)                                        AS generations,
    ROUND(COALESCE(a.ai_cost, 0), 4)                                  AS ai_cost,  -- 4 places: cents per user drift across 15k users
    -- what this user has earned the business so far, after card fees and AI generation cost
    ROUND(COALESCE(r.revenue, 0) * (1 - cfg.payment_fee_pct) - COALESCE(a.ai_cost, 0), 2) AS gross_profit
INTO build.fct_users
FROM staging.users AS u
CROSS JOIN ops.run_config AS cfg
LEFT JOIN milestones            AS m ON m.user_id = u.user_id
LEFT JOIN staging.subscriptions AS s ON s.user_id = u.user_id
LEFT JOIN revenue               AS r ON r.user_id = u.user_id
LEFT JOIN ai                    AS a ON a.user_id = u.user_id;
GO
