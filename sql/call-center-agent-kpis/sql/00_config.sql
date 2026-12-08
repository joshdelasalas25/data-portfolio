-- Run parameters. Change these, not the queries.
SET VARIABLE shift_end       = INTERVAL '17 hours 30 minutes';  -- missing logout = end of shift
SET VARIABLE max_reject_rate = 0.01;    -- a dialer export rejecting over 1% of rows fails the run
SET VARIABLE new_hire_days   = 90;      -- agents with less tenure than this are flagged as ramping
SET VARIABLE flag_ratio      = 1.30;    -- how far from the team median before an agent is flagged

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS marts;
CREATE SCHEMA IF NOT EXISTS ops;

CREATE TABLE IF NOT EXISTS ops.run_log (run_id BIGINT, started_at TIMESTAMP, finished_at TIMESTAMP, status VARCHAR);
INSERT INTO ops.run_log SELECT coalesce(max(run_id), 0) + 1, current_timestamp, NULL, 'running' FROM ops.run_log;
