-- Agents, CRM lead outcomes and QA scores.

CREATE OR REPLACE TABLE staging.agents AS
SELECT
    clean_id(agent_id)        AS agent_id,
    clean_text(agent_name)    AS agent_name,
    clean_text(team)          AS team,
    clean_text(supervisor)    AS supervisor,
    clean_text(hire_date)::DATE AS hire_date
FROM raw.agents;

-- One row per lead. status is the client's final word: Won, Lost, Rejected by Client (the
-- client's sales team says the lead never met the criteria), or a calling outcome.
CREATE OR REPLACE TABLE staging.leads AS
SELECT
    clean_id(lead_id)                          AS lead_id,
    clean_text(source)                         AS source,
    clean_text(state)                          AS state,
    parse_ts(created_at)                       AS created_ts,
    clean_text(status)                         AS status,
    parse_ts(qualified_at)                     AS qualified_ts,
    try_cast(clean_text(closed_at) AS DATE)    AS closed_date,
    try_cast(deal_value AS DECIMAL(10, 2))     AS deal_value
FROM raw.crm_leads;

CREATE OR REPLACE TABLE staging.qa_scores AS
SELECT
    call_id,
    clean_id(agent_id)                         AS agent_id,
    try_cast(clean_text(reviewed_at) AS DATE)  AS reviewed_date,
    clean_text(reviewer)                       AS reviewer,
    parse_score(score)                         AS score
FROM raw.qa_scores;

INSERT INTO ops.clean_stats
SELECT 'qa_scores', (SELECT count(*) FROM raw.qa_scores), 0, count(*),
       (SELECT count(*) FROM raw.qa_scores WHERE score LIKE '%\%%' ESCAPE '\') || ' scores typed as percentages'
FROM staging.qa_scores;
