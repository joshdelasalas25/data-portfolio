-- Stop the run if any blocking check failed. error() aborts the script, so the export never runs
-- and Power BI keeps reading the last good files.

SELECT CASE
    WHEN count(*) > 0 THEN error('Blocking data checks failed: ' || string_agg(check_name, ', '))
    ELSE 'all blocking checks passed'
END AS gate
FROM ops.check_results
WHERE severity = 'error' AND failing_rows > 0;
