-- Data checks. Each counts the rows that break a rule; 0 = pass.
SET NOCOUNT ON;

DROP TABLE IF EXISTS ops.check_results;
CREATE TABLE ops.check_results (
    check_name varchar(50), severity varchar(10), description varchar(200), failing_rows int,
    checked_at datetime2(0) DEFAULT SYSUTCDATETIME()
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'spend_parsed', 'error', 'every spend value parsed to a number', COUNT(*)
FROM staging.meta_ads WHERE spend IS NULL

UNION ALL
SELECT 'spend_ties_out', 'error', 'spend in marts equals spend in staging, to the cent', COUNT(*)
FROM (SELECT (SELECT SUM(spend) FROM staging.meta_ads) AS a, (SELECT SUM(spend) FROM build.adset_monthly) AS b) AS t
WHERE ABS(a - b) > 0.01

UNION ALL
SELECT 'users_unique', 'error', 'one row per user in fct_users', COUNT(*)
FROM (SELECT user_id FROM build.fct_users GROUP BY user_id HAVING COUNT(*) > 1) AS d

UNION ALL
SELECT 'channels_mapped', 'error', 'every utm_source maps to a channel', COUNT(*)
FROM staging.users WHERE channel = 'Unmapped'

UNION ALL
SELECT 'adsets_mapped', 'warn', 'every Meta user maps to a campaign and ad set', COUNT(*)
FROM staging.users WHERE channel = 'Meta Ads' AND adset_name = 'Unmapped'

UNION ALL
-- after removing double-fired events, product analytics and billing must agree on who bought
SELECT 'checkouts_match_billing', 'error', 'deduplicated checkout events = subscriptions', ABS(
    (SELECT COUNT(*) FROM staging.events WHERE event_name = 'checkout_completed')
  - (SELECT COUNT(*) FROM staging.subscriptions))

UNION ALL
SELECT 'payments_after_start', 'error', 'no payment before its subscription started', COUNT(*)
FROM staging.payments AS p JOIN staging.subscriptions AS s ON s.user_id = p.user_id
WHERE p.charged_at < s.started_at

UNION ALL
SELECT 'ai_cost_ties_out', 'error', 'AI cost in fct_users equals staging, to the dollar', COUNT(*)
FROM (SELECT (SELECT SUM(cost_usd) FROM staging.ai_usage) AS a, (SELECT SUM(ai_cost) FROM build.fct_users) AS b) AS t
WHERE ABS(a - b) > 1

UNION ALL
SELECT 'dupe_rate', 'warn', 'double-fired checkout events under max_dupe_rate', COUNT(*)
FROM ops.clean_stats CROSS JOIN ops.run_config AS cfg
WHERE table_name = 'events'
  AND CAST(rows_removed AS float) / (SELECT COUNT(*) FROM staging.events WHERE event_name = 'checkout_completed') > cfg.max_dupe_rate;
GO
