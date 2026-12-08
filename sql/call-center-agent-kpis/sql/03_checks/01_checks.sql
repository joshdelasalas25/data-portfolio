-- Data checks. Each counts the rows that break a rule; 0 = pass.

CREATE OR REPLACE TABLE ops.check_results (
    check_name VARCHAR, severity VARCHAR, description VARCHAR, failing_rows BIGINT,
    checked_at TIMESTAMP DEFAULT current_timestamp
);

INSERT INTO ops.check_results (check_name, severity, description, failing_rows)

SELECT 'reject_rate', 'error', 'dialer rows quarantined under max_reject_rate', count(*)
FROM ops.clean_stats
WHERE table_name = 'dialer_calls'
  AND (SELECT count(*) FROM ops.rejects WHERE source_table = 'dialer_calls') / rows_in > getvariable('max_reject_rate')

UNION ALL
SELECT 'calls_unique', 'error', 'one row per call_id', count(*)
FROM (SELECT call_id FROM staging.calls GROUP BY call_id HAVING count(*) > 1)

UNION ALL
SELECT 'agents_known', 'error', 'every call belongs to an agent in agents.csv', count(*)
FROM staging.calls WHERE agent_id NOT IN (SELECT agent_id FROM staging.agents)

UNION ALL
SELECT 'dispositions_mapped', 'error', 'every dialer label maps through disposition_map.csv', count(*)
FROM staging.calls WHERE disposition IS NULL

UNION ALL
SELECT 'leads_known', 'error', 'every call points to a lead in the CRM', count(*)
FROM staging.calls WHERE lead_id NOT IN (SELECT lead_id FROM staging.leads)

UNION ALL
-- the dialer and the CRM must agree on who was qualified, in both directions
SELECT 'qualified_in_crm', 'error', 'every Qualified call has a qualified date in the CRM', count(*)
FROM staging.calls AS c JOIN staging.leads AS l USING (lead_id)
WHERE c.is_qualified AND l.qualified_ts IS NULL

UNION ALL
SELECT 'crm_qualified_have_call', 'error', 'every CRM-qualified lead has a Qualified call', count(*)
FROM staging.leads AS l
WHERE l.qualified_ts IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM staging.calls AS c WHERE c.lead_id = l.lead_id AND c.is_qualified)

UNION ALL
SELECT 'dials_tie_out', 'error', 'daily rollup has every call, no more, no less', abs(
    (SELECT sum(dials) FROM marts.agent_daily) - (SELECT count(*) FROM marts.fct_calls))

UNION ALL
SELECT 'qa_in_range', 'error', 'every QA score parsed and between 0 and 100', count(*)
FROM staging.qa_scores WHERE score IS NULL OR score NOT BETWEEN 0 AND 100

UNION ALL
SELECT 'calls_in_session', 'warn', 'calls placed while the agent was logged in', count(*)
FROM staging.calls AS c
WHERE NOT EXISTS (
    SELECT 1 FROM staging.sessions AS s
    WHERE s.agent_id = c.agent_id AND c.call_ts BETWEEN s.login_ts AND s.logout_ts)

UNION ALL
SELECT 'logouts_recorded', 'warn', 'sessions with a real logout (missing ones are capped at shift end)', count(*)
FROM staging.sessions WHERE logout_imputed;
