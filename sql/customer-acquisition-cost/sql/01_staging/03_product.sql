-- Product analytics events. The checkout event is tagged on both the client and the server,
-- so the same purchase sometimes lands twice, a few seconds apart. Keep the first of any
-- repeat inside the dedupe window.

CREATE OR REPLACE TABLE staging.events AS
WITH typed AS (
    SELECT event_id, user_id, clean_text(event_name) AS event_name, parse_ts(event_ts) AS event_ts
    FROM raw.events
),
with_prev AS (
    SELECT
        *,
        lag(event_ts) OVER (PARTITION BY user_id, event_name ORDER BY event_ts, event_id) AS prev_ts
    FROM typed
)
SELECT event_id, user_id, event_name, event_ts
FROM with_prev
WHERE prev_ts IS NULL
   OR date_diff('second', prev_ts, event_ts) > getvariable('dedupe_seconds');

INSERT INTO ops.clean_stats
SELECT 'events', (SELECT count(*) FROM raw.events),
       (SELECT count(*) FROM raw.events) - (SELECT count(*) FROM staging.events),
       (SELECT count(*) FROM staging.events), 'double-fired events removed';
