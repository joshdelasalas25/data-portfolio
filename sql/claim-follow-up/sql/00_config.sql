-- Run parameters. Change these, not the queries.
SET NOCOUNT ON;

IF SCHEMA_ID('raw')     IS NULL EXEC ('CREATE SCHEMA raw');
IF SCHEMA_ID('staging') IS NULL EXEC ('CREATE SCHEMA staging');
IF SCHEMA_ID('build')   IS NULL EXEC ('CREATE SCHEMA build');    -- marts are built and checked here
IF SCHEMA_ID('marts')   IS NULL EXEC ('CREATE SCHEMA marts');    -- what Power BI reads, replaced only by a passing run
IF SCHEMA_ID('ops')     IS NULL EXEC ('CREATE SCHEMA ops');
GO

DROP TABLE IF EXISTS ops.run_config;
CREATE TABLE ops.run_config (
    as_of_date          date          NOT NULL,   -- export date; every age is measured from here
    period_start        date          NOT NULL,   -- first day of the scorecard period
    credit_window_days  int           NOT NULL,   -- a payment this many days or fewer after a rebill or appeal credits it
    snooze_grace_days   int           NOT NULL,   -- a snooze date this far in the past means the claim fell off the list
    max_reject_rate     decimal(9, 4) NOT NULL,   -- a table rejecting more than this share of rows fails the run
    balance_tolerance   decimal(9, 2) NOT NULL    -- dollars; billed - receipts - adjustments vs the exported balance
);
INSERT INTO ops.run_config VALUES ('2025-12-31', '2025-07-01', 60, 7, 0.01, 0.01);

-- One row per run, closed out by the publish step. A run that dies mid-way stays 'running'.
IF OBJECT_ID('ops.run_log') IS NULL
    CREATE TABLE ops.run_log (
        run_id      int IDENTITY PRIMARY KEY,
        started_at  datetime2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
        finished_at datetime2(0) NULL,
        status      varchar(20)  NOT NULL DEFAULT 'running'
    );
INSERT INTO ops.run_log DEFAULT VALUES;
GO
