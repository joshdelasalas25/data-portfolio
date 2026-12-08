-- Subscription retention by start month. A cohort only counts toward month N once all of
-- its members could have reached month N, so recent cohorts don't drag the curve down.

CREATE OR REPLACE TABLE marts.cohort_retention AS
WITH subs AS (
    SELECT date_trunc('month', started_at)::DATE AS cohort_month, started_at, canceled_at
    FROM staging.subscriptions
),
offsets AS (
    SELECT unnest(range(0, 12)) AS months_since_start
)
SELECT
    s.cohort_month,
    o.months_since_start,
    count(*)                                                                   AS eligible,
    count(*) FILTER (
        WHERE s.canceled_at IS NULL
           OR s.canceled_at > s.started_at + to_months(o.months_since_start)
    )                                                                          AS still_subscribed,
    round(still_subscribed / eligible, 4)                                      AS retention
FROM subs AS s
CROSS JOIN offsets AS o
WHERE s.started_at + to_months(o.months_since_start) <= getvariable('as_of')
GROUP BY s.cohort_month, o.months_since_start;
