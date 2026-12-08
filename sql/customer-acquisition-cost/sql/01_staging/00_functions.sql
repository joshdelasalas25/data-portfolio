-- Reusable cleaning functions, written as single expressions so SQL Server can inline them.

-- SCHEMABINDING locks a function while another depends on it, so drop all of them before recreating.
DROP FUNCTION IF EXISTS dbo.parse_money, dbo.parse_ts, dbo.clean_text;
GO

CREATE FUNCTION dbo.clean_text (@s nvarchar(4000))
RETURNS nvarchar(4000) WITH SCHEMABINDING AS
BEGIN
    RETURN CASE WHEN TRIM(@s) IN ('', 'NULL', 'null', 'N/A', '(none)') THEN NULL ELSE TRIM(@s) END;
END;
GO

-- '$1,234.50' -> 1234.50
CREATE FUNCTION dbo.parse_money (@s nvarchar(4000))
RETURNS decimal(12, 2) WITH SCHEMABINDING AS
BEGIN
    RETURN TRY_CAST(REPLACE(REPLACE(dbo.clean_text(@s), '$', ''), ',', '') AS decimal(12, 2));
END;
GO

-- ISO-8601 with a trailing Z, as the product and billing systems export it (style 127)
CREATE FUNCTION dbo.parse_ts (@s nvarchar(4000))
RETURNS datetime2(0) WITH SCHEMABINDING AS
BEGIN
    RETURN TRY_CONVERT(datetime2(0), dbo.clean_text(@s), 127);
END;
GO
