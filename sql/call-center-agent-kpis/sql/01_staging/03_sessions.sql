-- Phone system login sessions. When an agent forgets to log out the logout is blank; cap the
-- session at the end of the shift so logged-in time stays realistic, and keep a flag.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.sessions;

SELECT
    dbo.clean_id(s.agent_id)                                                   AS agent_id,
    dbo.parse_ts(s.login_at)                                                   AS login_ts,
    COALESCE(dbo.parse_ts(s.logout_at),
             DATEADD(second, DATEDIFF(second, CAST('00:00' AS time(0)), cfg.shift_end),
                     CAST(CAST(dbo.parse_ts(s.login_at) AS date) AS datetime2(0)))) AS logout_ts,
    CAST(IIF(dbo.parse_ts(s.logout_at) IS NULL, 1, 0) AS bit)                  AS logout_imputed
INTO staging.sessions
FROM raw.agent_sessions AS s
CROSS JOIN ops.run_config AS cfg
WHERE dbo.parse_ts(s.login_at) IS NOT NULL;

INSERT INTO ops.clean_stats
SELECT 'agent_sessions', (SELECT COUNT(*) FROM raw.agent_sessions), 0, COUNT(*),
       CONCAT(COUNT(CASE WHEN logout_imputed = 1 THEN 1 END), ' missing logouts capped at end of shift')
FROM staging.sessions;
GO
