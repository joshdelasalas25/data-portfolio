-- Move the freshly built tables from build into marts in one transaction. Power BI reads marts,
-- so it sees either the whole previous run or the whole new one, never a mix.
SET NOCOUNT ON;
SET XACT_ABORT ON;   -- any error rolls the whole swap back

DECLARE @swap nvarchar(max) = N'';
SELECT @swap += CONCAT(N'DROP TABLE IF EXISTS marts.', QUOTENAME(name), N'; ',
                       N'ALTER SCHEMA marts TRANSFER build.', QUOTENAME(name), N'; ')
FROM sys.tables
WHERE schema_id = SCHEMA_ID('build');

BEGIN TRANSACTION;
    EXEC sys.sp_executesql @swap;
    UPDATE ops.run_log SET finished_at = SYSUTCDATETIME(), status = 'success'
    WHERE run_id = (SELECT MAX(run_id) FROM ops.run_log);
COMMIT;

SELECT check_name, severity, failing_rows FROM ops.check_results;
GO
