-- Subscription retention by start month. A cohort only counts toward month N once all of
-- its members could have reached month N, so recent cohorts don't drag the curve down.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.cohort_retention;

WITH subs AS (
    SELECT CAST(DATETRUNC(month, started_at) AS date) AS cohort_month, started_at, canceled_at
    FROM staging.subscriptions
),
counted AS (
    SELECT
        s.cohort_month,
        o.value                                                                   AS months_since_start,
        COUNT(*)                                                                  AS eligible,
        COUNT(CASE WHEN s.canceled_at IS NULL
                     OR s.canceled_at > DATEADD(month, o.value, s.started_at) THEN 1 END) AS still_subscribed
    FROM subs AS s
    CROSS JOIN GENERATE_SERIES(0, 11) AS o
    CROSS JOIN ops.run_config AS cfg
    WHERE DATEADD(month, o.value, s.started_at) <= cfg.as_of
    GROUP BY s.cohort_month, o.value
)
SELECT *, ROUND(CAST(still_subscribed AS float) / eligible, 4) AS retention
INTO build.cohort_retention
FROM counted;
GO
