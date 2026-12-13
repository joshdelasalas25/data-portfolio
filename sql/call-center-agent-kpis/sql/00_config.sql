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
    shift_end       time(0)       NOT NULL,   -- missing logout = end of shift
    max_reject_rate decimal(5, 4) NOT NULL,   -- a dialer export rejecting over this share of rows fails the run
    new_hire_days   int           NOT NULL,   -- agents with less tenure than this are flagged as ramping
    flag_ratio      decimal(5, 2) NOT NULL,   -- how far from the floor median before an agent is flagged
    conversation_seconds int      NOT NULL    -- talk time before a pickup counts as a real conversation
);
GO
-- separate batch: compiled together, the insert would be checked against the old table's columns
INSERT INTO ops.run_config VALUES ('17:30', 0.01, 90, 1.30, 60);

IF OBJECT_ID('ops.run_log') IS NULL
    CREATE TABLE ops.run_log (
        run_id      int IDENTITY PRIMARY KEY,
        started_at  datetime2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
        finished_at datetime2(0) NULL,
        status      varchar(20)  NOT NULL DEFAULT 'running'
    );
INSERT INTO ops.run_log DEFAULT VALUES;
GO
