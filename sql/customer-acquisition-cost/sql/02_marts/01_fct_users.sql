-- One row per user: where they came from, how far they got, what they paid and what they cost.

CREATE OR REPLACE TABLE marts.fct_users AS
WITH milestones AS (
    SELECT
        user_id,
        min(event_ts) FILTER (WHERE event_name = 'first_video_created') AS activated_at,
        min(event_ts) FILTER (WHERE event_name = 'checkout_completed')  AS checkout_at
    FROM staging.events
    GROUP BY user_id
),
revenue AS (
    SELECT user_id, count(*) AS paid_months, sum(amount) AS revenue
    FROM staging.payments
    WHERE status = 'succeeded'
    GROUP BY user_id
),
ai AS (
    SELECT user_id, sum(generations) AS generations, sum(cost_usd) AS ai_cost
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
    date_trunc('month', u.signup_ts)::DATE                        AS signup_month,
    m.activated_at,
    s.started_at                                                  AS subscribed_at,
    s.plan,
    s.monthly_price,
    s.canceled_at,
    s.subscription_id IS NOT NULL                                 AS is_customer,
    s.subscription_id IS NOT NULL AND s.canceled_at IS NULL       AS is_active,
    coalesce(r.paid_months, 0)                                    AS paid_months,
    coalesce(r.revenue, 0)                                        AS revenue,
    round(coalesce(r.revenue, 0) * (1 - getvariable('payment_fee_pct')), 2) AS net_revenue,
    coalesce(a.generations, 0)                                    AS generations,
    round(coalesce(a.ai_cost, 0), 4)                              AS ai_cost,  -- 4 places: cents per user drift across 15k users
    -- what this user has earned the business so far, after card fees and AI generation cost
    round(coalesce(r.revenue, 0) * (1 - getvariable('payment_fee_pct')) - coalesce(a.ai_cost, 0), 2) AS gross_profit
FROM staging.users AS u
LEFT JOIN milestones            AS m USING (user_id)
LEFT JOIN staging.subscriptions AS s USING (user_id)
LEFT JOIN revenue               AS r USING (user_id)
LEFT JOIN ai                    AS a USING (user_id);
