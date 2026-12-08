-- Subscriptions, payments and AI generation cost.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.subscriptions, staging.payments, staging.ai_usage;

SELECT
    subscription_id,
    user_id,
    dbo.clean_text([plan])                    AS [plan],
    TRY_CAST(monthly_price AS decimal(8, 2))  AS monthly_price,
    dbo.parse_ts(started_at)                  AS started_at,
    dbo.parse_ts(canceled_at)                 AS canceled_at       -- NULL = still subscribed
INTO staging.subscriptions
FROM raw.subscriptions;

-- Failed charges stay in the table for auditing; revenue only counts status = 'succeeded'.
SELECT
    payment_id,
    user_id,
    dbo.parse_ts(charged_at)                  AS charged_at,
    TRY_CAST(amount_usd AS decimal(10, 2))    AS amount,
    dbo.clean_text(status)                    AS status
INTO staging.payments
FROM raw.payments;

-- One row per user, day, provider and model. output_units = seconds of video, or images.
SELECT
    user_id,
    CAST(dbo.clean_text(usage_date) AS date)  AS usage_date,
    dbo.clean_text(provider)                  AS provider,
    dbo.clean_text(model)                     AS model,
    TRY_CAST(generations AS int)              AS generations,
    TRY_CAST(output_units AS float)           AS output_units,
    TRY_CAST(cost_usd AS decimal(12, 4))      AS cost_usd
INTO staging.ai_usage
FROM raw.ai_usage;

INSERT INTO ops.clean_stats
SELECT 'payments', COUNT(*), COUNT(CASE WHEN status <> 'succeeded' THEN 1 END), COUNT(CASE WHEN status = 'succeeded' THEN 1 END),
       'failed charges kept, excluded from revenue'
FROM staging.payments
UNION ALL
SELECT 'ai_usage', (SELECT COUNT(*) FROM raw.ai_usage), 0, (SELECT COUNT(*) FROM staging.ai_usage), 'typed';
GO
