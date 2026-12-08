-- Product analytics events. The checkout event is tagged on both the client and the server,
-- so the same purchase sometimes lands twice, a few seconds apart. Keep the first of any
-- repeat inside the dedupe window.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.events;

WITH typed AS (
    SELECT event_id, user_id, dbo.clean_text(event_name) AS event_name, dbo.parse_ts(event_ts) AS event_ts
    FROM raw.events
),
with_prev AS (
    SELECT
        *,
        LAG(event_ts) OVER (PARTITION BY user_id, event_name ORDER BY event_ts, event_id) AS prev_ts
    FROM typed
)
SELECT w.event_id, w.user_id, w.event_name, w.event_ts
INTO staging.events
FROM with_prev AS w
CROSS JOIN ops.run_config AS cfg
WHERE w.prev_ts IS NULL
   OR DATEDIFF(second, w.prev_ts, w.event_ts) > cfg.dedupe_seconds;

INSERT INTO ops.clean_stats
SELECT 'events', (SELECT COUNT(*) FROM raw.events),
       (SELECT COUNT(*) FROM raw.events) - (SELECT COUNT(*) FROM staging.events),
       (SELECT COUNT(*) FROM staging.events), 'double-fired events removed';
GO
