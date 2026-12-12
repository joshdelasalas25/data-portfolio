-- Stop the run if any blocking check failed. THROW ends the script (sqlcmd runs with -b), so the
-- publish step never runs and Power BI keeps reading the last good marts tables.
SET NOCOUNT ON;

DECLARE @failed nvarchar(2000) =
    (SELECT STRING_AGG(check_name, ', ') FROM ops.check_results WHERE severity = 'error' AND failing_rows > 0);

IF @failed IS NOT NULL
BEGIN
    UPDATE ops.run_log SET finished_at = SYSUTCDATETIME(), status = 'failed'
    WHERE run_id = (SELECT MAX(run_id) FROM ops.run_log);
    DECLARE @msg nvarchar(2048) = CONCAT('Blocking data checks failed: ', @failed);
    THROW 50001, @msg, 1;
END;

PRINT 'all blocking checks passed';
GO
