-- Reusable cleaning functions, written as single expressions so SQL Server can inline them.

-- SCHEMABINDING locks a function while another depends on it, so drop all of them before recreating.
DROP FUNCTION IF EXISTS dbo.parse_score, dbo.parse_ts, dbo.parse_dialer_ts, dbo.clean_id, dbo.clean_text;
GO

CREATE FUNCTION dbo.clean_text (@s nvarchar(4000))
RETURNS nvarchar(4000) WITH SCHEMABINDING AS
BEGIN
    RETURN CASE WHEN TRIM(@s) IN ('', 'NULL', 'null', 'N/A') THEN NULL ELSE TRIM(@s) END;
END;
GO

-- ' a05' -> 'A05'
CREATE FUNCTION dbo.clean_id (@s nvarchar(4000))
RETURNS nvarchar(4000) WITH SCHEMABINDING AS
BEGIN
    RETURN UPPER(dbo.clean_text(@s));
END;
GO

-- The dialer exports US-style timestamps (style 101); the phone system and CRM export ISO (style 120).
CREATE FUNCTION dbo.parse_dialer_ts (@s nvarchar(4000))
RETURNS datetime2(0) WITH SCHEMABINDING AS
BEGIN
    RETURN TRY_CONVERT(datetime2(0), dbo.clean_text(@s), 101);
END;
GO

CREATE FUNCTION dbo.parse_ts (@s nvarchar(4000))
RETURNS datetime2(0) WITH SCHEMABINDING AS
BEGIN
    RETURN TRY_CONVERT(datetime2(0), dbo.clean_text(@s), 120);
END;
GO

-- QA scores are typed by hand: '85' and '85%' are the same score.
CREATE FUNCTION dbo.parse_score (@s nvarchar(4000))
RETURNS int WITH SCHEMABINDING AS
BEGIN
    RETURN TRY_CAST(REPLACE(dbo.clean_text(@s), '%', '') AS int);
END;
GO
