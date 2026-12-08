-- Run parameters. Change these, not the queries.
SET VARIABLE as_of           = TIMESTAMP '2025-12-31 23:59:59';  -- everything is measured up to here
SET VARIABLE dedupe_seconds  = 60;      -- same event, same user, within this many seconds = one event
SET VARIABLE payment_fee_pct = 0.03;    -- card processing fee taken from each payment
SET VARIABLE max_dupe_rate   = 0.05;    -- warn if more than 5% of checkout events were double-fired

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS marts;
CREATE SCHEMA IF NOT EXISTS ops;

CREATE TABLE IF NOT EXISTS ops.run_log (run_id BIGINT, started_at TIMESTAMP, finished_at TIMESTAMP, status VARCHAR);
INSERT INTO ops.run_log SELECT coalesce(max(run_id), 0) + 1, current_timestamp, NULL, 'running' FROM ops.run_log;
