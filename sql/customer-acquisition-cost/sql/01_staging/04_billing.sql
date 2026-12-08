-- Subscriptions, payments and AI generation cost.

CREATE OR REPLACE TABLE staging.subscriptions AS
SELECT
    subscription_id,
    user_id,
    clean_text(plan)                          AS plan,
    try_cast(monthly_price AS DECIMAL(8, 2))  AS monthly_price,
    parse_ts(started_at)                      AS started_at,
    parse_ts(canceled_at)                     AS canceled_at       -- NULL = still subscribed
FROM raw.subscriptions;

-- Failed charges stay in the table for auditing; revenue only counts status = 'succeeded'.
CREATE OR REPLACE TABLE staging.payments AS
SELECT
    payment_id,
    user_id,
    parse_ts(charged_at)                      AS charged_at,
    try_cast(amount_usd AS DECIMAL(10, 2))    AS amount,
    clean_text(status)                        AS status
FROM raw.payments;

-- One row per user, day, provider and model. output_units = seconds of video, or images.
CREATE OR REPLACE TABLE staging.ai_usage AS
SELECT
    user_id,
    clean_text(usage_date)::DATE              AS usage_date,
    clean_text(provider)                      AS provider,
    clean_text(model)                         AS model,
    try_cast(generations AS INTEGER)          AS generations,
    try_cast(output_units AS DOUBLE)          AS output_units,
    try_cast(cost_usd AS DECIMAL(12, 4))      AS cost_usd
FROM raw.ai_usage;

INSERT INTO ops.clean_stats
SELECT 'payments', count(*), count(*) FILTER (WHERE status <> 'succeeded'), count(*) FILTER (WHERE status = 'succeeded'),
       'failed charges kept, excluded from revenue'
FROM staging.payments
UNION ALL
SELECT 'ai_usage', (SELECT count(*) FROM raw.ai_usage), 0, (SELECT count(*) FROM staging.ai_usage), 'typed';
