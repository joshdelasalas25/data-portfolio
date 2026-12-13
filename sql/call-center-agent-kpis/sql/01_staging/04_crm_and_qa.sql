-- Agents, CRM lead outcomes and QA scores.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.agents, staging.leads, staging.qa_scores;

SELECT
    dbo.clean_id(agent_id)                     AS agent_id,
    dbo.clean_text(agent_name)                 AS agent_name,
    dbo.clean_text(team)                       AS team,
    dbo.clean_text(supervisor)                 AS supervisor,
    CAST(dbo.clean_text(hire_date) AS date)    AS hire_date
INTO staging.agents
FROM raw.agents;

-- One row per lead. status is the client's final word: Won, Lost, Rejected by Client (the
-- client's sales team says the lead never met the criteria), or a calling outcome.
-- A qualified lead has a meeting booked with the client's sales team: Held, No Show, or
-- Scheduled (still in the future when the export was taken).
SELECT
    dbo.clean_id(lead_id)                      AS lead_id,
    dbo.clean_text(source)                     AS source,
    dbo.clean_text(state)                      AS state,
    dbo.parse_ts(created_at)                   AS created_ts,
    dbo.clean_text(status)                     AS status,
    dbo.parse_ts(qualified_at)                 AS qualified_ts,
    TRY_CAST(dbo.clean_text(closed_at) AS date) AS closed_date,
    TRY_CAST(deal_value AS decimal(10, 2))     AS deal_value,
    dbo.parse_ts(meeting_at)                   AS meeting_ts,
    dbo.clean_text(meeting_status)             AS meeting_status
INTO staging.leads
FROM raw.crm_leads;

SELECT
    call_id,
    dbo.clean_id(agent_id)                     AS agent_id,
    TRY_CAST(dbo.clean_text(reviewed_at) AS date) AS reviewed_date,
    dbo.clean_text(reviewer)                   AS reviewer,
    dbo.parse_score(score)                     AS score
INTO staging.qa_scores
FROM raw.qa_scores;

INSERT INTO ops.clean_stats
SELECT 'qa_scores', (SELECT COUNT(*) FROM raw.qa_scores), 0, COUNT(*),
       CONCAT((SELECT COUNT(*) FROM raw.qa_scores WHERE score LIKE '%[%]%'), ' scores typed as percentages')
FROM staging.qa_scores;
GO
