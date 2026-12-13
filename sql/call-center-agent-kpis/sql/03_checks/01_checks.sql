-- Data checks. Each counts the rows that break a rule; 0 = pass.
SET NOCOUNT ON;

DROP TABLE IF EXISTS ops.check_results;
CREATE TABLE ops.check_results (
    check_name varchar(50), severity varchar(10), description varchar(200), failing_rows int,
    checked_at datetime2(0) DEFAULT SYSUTCDATETIME()
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'reject_rate', 'error', 'dialer rows quarantined under max_reject_rate', COUNT(*)
FROM ops.clean_stats CROSS JOIN ops.run_config AS cfg
WHERE table_name = 'dialer_calls'
  AND CAST((SELECT COUNT(*) FROM ops.rejects WHERE source_table = 'dialer_calls') AS float) / rows_in > cfg.max_reject_rate

UNION ALL
SELECT 'calls_unique', 'error', 'one row per call_id', COUNT(*)
FROM (SELECT call_id FROM staging.calls GROUP BY call_id HAVING COUNT(*) > 1) AS d

UNION ALL
SELECT 'agents_known', 'error', 'every call belongs to an agent in agents.csv', COUNT(*)
FROM staging.calls WHERE agent_id NOT IN (SELECT agent_id FROM staging.agents)

UNION ALL
SELECT 'dispositions_mapped', 'error', 'every dialer label maps through disposition_map.csv', COUNT(*)
FROM staging.calls WHERE disposition IS NULL

UNION ALL
SELECT 'leads_known', 'error', 'every call points to a lead in the CRM', COUNT(*)
FROM staging.calls WHERE lead_id NOT IN (SELECT lead_id FROM staging.leads)

UNION ALL
-- the dialer and the CRM must agree on who was qualified, in both directions
SELECT 'qualified_in_crm', 'error', 'every Qualified call has a qualified date in the CRM', COUNT(*)
FROM staging.calls AS c JOIN staging.leads AS l ON l.lead_id = c.lead_id
WHERE c.is_qualified = 1 AND l.qualified_ts IS NULL

UNION ALL
SELECT 'crm_qualified_have_call', 'error', 'every CRM-qualified lead has a Qualified call', COUNT(*)
FROM staging.leads AS l
WHERE l.qualified_ts IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM staging.calls AS c WHERE c.lead_id = l.lead_id AND c.is_qualified = 1)

UNION ALL
SELECT 'dials_tie_out', 'error', 'daily rollup has every call, no more, no less', ABS(
    (SELECT SUM(dials) FROM build.agent_daily) - (SELECT COUNT(*) FROM build.fct_calls))

UNION ALL
-- each pipeline stage sits inside the one before it: no conversation without a pickup, and so on
SELECT 'stages_nested', 'error', 'each pipeline stage sits inside the one before it', COUNT(*)
FROM build.fct_calls
WHERE (is_conversation = 1 AND is_pickup = 0)
   OR (is_open = 1 AND is_conversation = 0)
   OR (is_qualified = 1 AND is_open = 0)

UNION ALL
SELECT 'meetings_recorded', 'error', 'every qualified lead has a meeting date and a known status', COUNT(*)
FROM staging.leads
WHERE qualified_ts IS NOT NULL
  AND (meeting_ts IS NULL OR meeting_ts < qualified_ts OR COALESCE(meeting_status, '') NOT IN ('Held', 'No Show', 'Scheduled'))

UNION ALL
SELECT 'outcomes_need_meeting', 'error', 'every Won or Rejected lead had its meeting held', COUNT(*)
FROM staging.leads
WHERE status IN ('Won', 'Rejected by Client') AND COALESCE(meeting_status, '') <> 'Held'

UNION ALL
SELECT 'pipeline_tie_out', 'error', 'pipeline floor total matches the call table and the CRM', ABS(
    (SELECT dials FROM build.agent_pipeline WHERE row_type = 'floor total') - (SELECT COUNT(*) FROM build.fct_calls)) + ABS(
    (SELECT meetings_set FROM build.agent_pipeline WHERE row_type = 'floor total') - (SELECT COUNT(*) FROM staging.leads WHERE qualified_ts IS NOT NULL))

UNION ALL
SELECT 'qa_in_range', 'error', 'every QA score parsed and between 0 and 100', COUNT(*)
FROM staging.qa_scores WHERE score IS NULL OR score NOT BETWEEN 0 AND 100

UNION ALL
SELECT 'calls_in_session', 'warn', 'calls placed while the agent was logged in', COUNT(*)
FROM staging.calls AS c
WHERE NOT EXISTS (
    SELECT 1 FROM staging.sessions AS s
    WHERE s.agent_id = c.agent_id AND c.call_ts BETWEEN s.login_ts AND s.logout_ts)

UNION ALL
SELECT 'logouts_recorded', 'warn', 'sessions with a real logout (missing ones are capped at shift end)', COUNT(*)
FROM staging.sessions WHERE logout_imputed = 1;
GO
