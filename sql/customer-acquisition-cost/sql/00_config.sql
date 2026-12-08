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
    as_of           datetime2(0)  NOT NULL,   -- everything is measured up to here
    dedupe_seconds  int           NOT NULL,   -- same event, same user, within this many seconds = one event
    payment_fee_pct decimal(5, 4) NOT NULL,   -- card processing fee taken from each payment
    max_dupe_rate   decimal(5, 4) NOT NULL    -- warn if more than this share of checkout events were double-fired
);
INSERT INTO ops.run_config VALUES ('2025-12-31 23:59:59', 60, 0.03, 0.05);

IF OBJECT_ID('ops.run_log') IS NULL
    CREATE TABLE ops.run_log (
        run_id      int IDENTITY PRIMARY KEY,
        started_at  datetime2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
        finished_at datetime2(0) NULL,
        status      varchar(20)  NOT NULL DEFAULT 'running'
    );
INSERT INTO ops.run_log DEFAULT VALUES;
GO
