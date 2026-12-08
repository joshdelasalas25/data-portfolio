-- Run parameters. Change these, not the queries.
SET VARIABLE as_of_date         = DATE '2026-01-31';  -- aging and "pending" are measured from here
SET VARIABLE variance_tolerance = 0.50;               -- dollars; smaller differences count as paid in full
SET VARIABLE max_reject_rate    = 0.03;               -- a table rejecting more than 3% of rows fails the run
SET VARIABLE max_unmatched_rate = 0.01;               -- warn when over 1% of payments match no claim

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS marts;
CREATE SCHEMA IF NOT EXISTS ops;

-- One row per run, closed out by the export step. A run that dies mid-way stays 'running'.
CREATE TABLE IF NOT EXISTS ops.run_log (
    run_id      BIGINT,
    started_at  TIMESTAMP,
    finished_at TIMESTAMP,
    status      VARCHAR
);
INSERT INTO ops.run_log
SELECT coalesce(max(run_id), 0) + 1, current_timestamp, NULL, 'running' FROM ops.run_log;
