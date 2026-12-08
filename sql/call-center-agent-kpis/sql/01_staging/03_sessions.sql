-- Phone system login sessions. When an agent forgets to log out the logout is blank; cap the
-- session at the end of the shift so logged-in time stays realistic, and keep a flag.

CREATE OR REPLACE TABLE staging.sessions AS
SELECT
    clean_id(agent_id)                                                         AS agent_id,
    parse_ts(login_at)                                                         AS login_ts,
    coalesce(parse_ts(logout_at), parse_ts(login_at)::DATE + getvariable('shift_end')) AS logout_ts,
    parse_ts(logout_at) IS NULL                                                AS logout_imputed
FROM raw.agent_sessions
WHERE parse_ts(login_at) IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'agent_sessions', (SELECT count(*) FROM raw.agent_sessions), 0, count(*),
       count(*) FILTER (WHERE logout_imputed) || ' missing logouts capped at end of shift'
FROM staging.sessions;
