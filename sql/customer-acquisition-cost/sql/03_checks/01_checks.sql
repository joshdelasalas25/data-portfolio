-- Data checks. Each counts the rows that break a rule; 0 = pass.

CREATE OR REPLACE TABLE ops.check_results (
    check_name VARCHAR, severity VARCHAR, description VARCHAR, failing_rows BIGINT,
    checked_at TIMESTAMP DEFAULT current_timestamp
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'spend_parsed', 'error', 'every spend value parsed to a number', count(*)
FROM staging.meta_ads WHERE spend IS NULL

UNION ALL
SELECT 'spend_ties_out', 'error', 'spend in marts equals spend in staging, to the cent', count(*)
FROM (SELECT (SELECT sum(spend) FROM staging.meta_ads) AS a, (SELECT sum(spend) FROM marts.adset_monthly) AS b)
WHERE abs(a - b) > 0.01

UNION ALL
SELECT 'users_unique', 'error', 'one row per user in fct_users', count(*)
FROM (SELECT user_id FROM marts.fct_users GROUP BY user_id HAVING count(*) > 1)

UNION ALL
SELECT 'channels_mapped', 'error', 'every utm_source maps to a channel', count(*)
FROM staging.users WHERE channel = 'Unmapped'

UNION ALL
SELECT 'adsets_mapped', 'warn', 'every Meta user maps to a campaign and ad set', count(*)
FROM staging.users WHERE channel = 'Meta Ads' AND adset_name = 'Unmapped'

UNION ALL
-- after removing double-fired events, product analytics and billing must agree on who bought
SELECT 'checkouts_match_billing', 'error', 'deduplicated checkout events = subscriptions', abs(
    (SELECT count(*) FROM staging.events WHERE event_name = 'checkout_completed')
  - (SELECT count(*) FROM staging.subscriptions))

UNION ALL
SELECT 'payments_after_start', 'error', 'no payment before its subscription started', count(*)
FROM staging.payments AS p JOIN staging.subscriptions AS s USING (user_id)
WHERE p.charged_at < s.started_at

UNION ALL
SELECT 'ai_cost_ties_out', 'error', 'AI cost in fct_users equals staging, to the dollar', count(*)
FROM (SELECT (SELECT sum(cost_usd) FROM staging.ai_usage) AS a, (SELECT sum(ai_cost) FROM marts.fct_users) AS b)
WHERE abs(a - b) > 1

UNION ALL
SELECT 'dupe_rate', 'warn', 'double-fired checkout events under max_dupe_rate', count(*)
FROM ops.clean_stats
WHERE table_name = 'events'
  AND rows_removed / (SELECT count(*) FROM staging.events WHERE event_name = 'checkout_completed') > getvariable('max_dupe_rate');
