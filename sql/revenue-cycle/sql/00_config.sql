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
    as_of_date          date          NOT NULL,   -- the export date; aging is measured from here
    snapshot_start      date          NOT NULL,   -- first month-end in the A/R history
    max_reject_rate     decimal(9, 4) NOT NULL,   -- a table rejecting more than this share of rows fails the run
    tie_out_tolerance   decimal(9, 2) NOT NULL,   -- dollars; A/R vs the system's month-end report, per practice and bucket
    variance_tolerance  decimal(9, 2) NOT NULL,   -- dollars; smaller payment shortfalls count as paid to contract
    ins_61_90_target    decimal(9, 4) NOT NULL,   -- insurance A/R aged 61-90 days should stay at or under this share
    filing_risk_days    int           NOT NULL    -- open denials with fewer days than this left to refile are at risk
);
INSERT INTO ops.run_config VALUES ('2025-12-31', '2024-12-31', 0.01, 1.00, 1.00, 0.06, 30);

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
