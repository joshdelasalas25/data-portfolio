-- Land every file as text; typing happens in staging. $(data_dir) is passed in by run.sh.
SET NOCOUNT ON;

DROP TABLE IF EXISTS raw.dialer_calls, raw.agent_sessions, raw.agents, raw.crm_leads, raw.qa_scores, raw.disposition_map;

CREATE TABLE raw.dialer_calls (
    call_id nvarchar(400), call_start nvarchar(400), agent_id nvarchar(400), lead_id nvarchar(400),
    disposition nvarchar(400), ring_seconds nvarchar(400), talk_seconds nvarchar(400), wrap_seconds nvarchar(400)
);
CREATE TABLE raw.agent_sessions  (agent_id nvarchar(400), login_at nvarchar(400), logout_at nvarchar(400));
CREATE TABLE raw.agents          (agent_id nvarchar(400), agent_name nvarchar(400), team nvarchar(400), supervisor nvarchar(400), hire_date nvarchar(400));
CREATE TABLE raw.crm_leads (
    lead_id nvarchar(400), source nvarchar(400), state nvarchar(400), created_at nvarchar(400), status nvarchar(400),
    qualified_at nvarchar(400), closed_at nvarchar(400), deal_value nvarchar(400),
    meeting_at nvarchar(400), meeting_status nvarchar(400)
);
CREATE TABLE raw.qa_scores       (call_id nvarchar(400), agent_id nvarchar(400), reviewed_at nvarchar(400), reviewer nvarchar(400), score nvarchar(400));
CREATE TABLE raw.disposition_map (
    raw_label nvarchar(400), disposition nvarchar(400), is_contact nvarchar(400), is_qualified nvarchar(400),
    is_pickup nvarchar(400), is_open nvarchar(400)
);
GO
-- separate batch: compiled together, each load would be checked against the old table's columns

BULK INSERT raw.dialer_calls    FROM '$(data_dir)/dialer_calls.csv'    WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a', TABLOCK);
BULK INSERT raw.agent_sessions  FROM '$(data_dir)/agent_sessions.csv'  WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.agents          FROM '$(data_dir)/agents.csv'          WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.crm_leads       FROM '$(data_dir)/crm_leads.csv'       WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.qa_scores       FROM '$(data_dir)/qa_scores.csv'       WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.disposition_map FROM '$(data_dir)/disposition_map.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');

DROP TABLE IF EXISTS ops.clean_stats, ops.rejects;
CREATE TABLE ops.clean_stats (table_name varchar(50), rows_in int, rows_removed int, rows_out int, note varchar(200));
CREATE TABLE ops.rejects (source_table varchar(50), record_id nvarchar(400), reject_reason varchar(100), raw_values nvarchar(2000));
GO
