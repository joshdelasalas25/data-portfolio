-- Reusable cleaning functions. Every staging query uses these, so a fix lands everywhere at once.
-- Written as single expressions so SQL Server can inline them into the calling query.

-- SCHEMABINDING locks a function while another depends on it, so drop all of them before recreating.
DROP FUNCTION IF EXISTS dbo.parse_money, dbo.parse_datetime, dbo.parse_date, dbo.lookup_key, dbo.clean_key, dbo.clean_text;
GO

-- Trim, collapse inner whitespace, and turn common blank markers into NULL.
-- The NCHAR(7) swap collapses any run of spaces to one without a loop.
CREATE FUNCTION dbo.clean_text (@s nvarchar(4000))
RETURNS nvarchar(4000) WITH SCHEMABINDING AS
BEGIN
    RETURN CASE
        WHEN TRIM(@s) IN ('', 'NULL', 'null', 'N/A', 'n/a', 'NA') THEN NULL
        ELSE TRIM(REPLACE(REPLACE(REPLACE(
                 REPLACE(REPLACE(REPLACE(@s, CHAR(9), ' '), CHAR(13), ' '), CHAR(10), ' '),
                 ' ', ' ' + NCHAR(7)), NCHAR(7) + ' ', ''), NCHAR(7), ''))
    END;
END;
GO

-- Codes: uppercase, no spaces. ' noRec ' -> 'NOREC'
CREATE FUNCTION dbo.clean_key (@s nvarchar(4000))
RETURNS nvarchar(4000) WITH SCHEMABINDING AS
BEGIN
    RETURN UPPER(REPLACE(dbo.clean_text(@s), ' ', ''));
END;
GO

-- Matching form for free-text labels. ' BRIANNA  HOLT ' -> 'briannaholt'
-- Only used on short label columns, so a loop is fine here.
CREATE FUNCTION dbo.lookup_key (@s nvarchar(4000))
RETURNS nvarchar(4000) AS
BEGIN
    DECLARE @k nvarchar(4000) = LOWER(@s) COLLATE Latin1_General_100_BIN2;
    DECLARE @pos int = PATINDEX('%[^a-z0-9]%', @k);
    WHILE @pos > 0
    BEGIN
        SET @k = STUFF(@k, @pos, 1, '');
        SET @pos = PATINDEX('%[^a-z0-9]%', @k);
    END;
    RETURN @k;
END;
GO

-- The exports mix date formats. Try each explicitly; anything else (e.g. '13/45/2025') -> NULL.
-- Style 23 = yyyy-mm-dd, 101 = mm/dd/yyyy, 106 = dd mon yyyy.
CREATE FUNCTION dbo.parse_date (@s nvarchar(4000))
RETURNS date WITH SCHEMABINDING AS
BEGIN
    RETURN COALESCE(
        TRY_CONVERT(date, dbo.clean_text(@s), 23),
        TRY_CONVERT(date, dbo.clean_text(@s), 101),
        TRY_CONVERT(date, REPLACE(dbo.clean_text(@s), '-', ' '), 106)
    );
END;
GO

-- '$1,234.50' -> 1234.50, '(12.50)' and '-12.50' -> -12.50 (voids and reversals), junk -> NULL
CREATE FUNCTION dbo.parse_money (@s nvarchar(4000))
RETURNS decimal(12, 2) WITH SCHEMABINDING AS
BEGIN
    RETURN CASE WHEN dbo.clean_text(@s) LIKE '(%)' OR dbo.clean_text(@s) LIKE '-%' THEN -1 ELSE 1 END
         * TRY_CAST(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(dbo.clean_text(@s),
               '$', ''), ',', ''), '(', ''), ')', ''), '-', '') AS decimal(12, 2));
END;
GO

-- Activity timestamps arrive as '2025-07-01 09:14' or '07/01/2025 09:14 AM'. Style 120 and 101 cover both.
CREATE FUNCTION dbo.parse_datetime (@s nvarchar(4000))
RETURNS datetime2(0) WITH SCHEMABINDING AS
BEGIN
    RETURN COALESCE(
        TRY_CONVERT(datetime2(0), dbo.clean_text(@s), 120),
        TRY_CONVERT(datetime2(0), dbo.clean_text(@s), 101)
    );
END;
GO
