-- Land every file as text; typing happens in staging.

CREATE OR REPLACE TABLE raw.dialer_calls    AS SELECT * FROM read_csv('data/dialer_calls.csv',    all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.agent_sessions  AS SELECT * FROM read_csv('data/agent_sessions.csv',  all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.agents          AS SELECT * FROM read_csv('data/agents.csv',          all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.crm_leads       AS SELECT * FROM read_csv('data/crm_leads.csv',       all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.qa_scores       AS SELECT * FROM read_csv('data/qa_scores.csv',       all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.disposition_map AS SELECT * FROM read_csv('data/disposition_map.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE ops.clean_stats (table_name VARCHAR, rows_in BIGINT, rows_removed BIGINT, rows_out BIGINT, note VARCHAR);
CREATE OR REPLACE TABLE ops.rejects (source_table VARCHAR, record_id VARCHAR, reject_reason VARCHAR, raw_values VARCHAR);
