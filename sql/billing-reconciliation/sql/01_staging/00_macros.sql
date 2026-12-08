-- Reusable cleaning functions. Every staging query uses these, so a fix lands everywhere at once.

-- Trim, collapse inner whitespace, and turn common blank markers into NULL.
CREATE OR REPLACE MACRO clean_text(s) AS
    CASE WHEN trim(s) IN ('', 'NULL', 'null', 'N/A', 'n/a', 'NA') THEN NULL
         ELSE trim(regexp_replace(s, '\s+', ' ', 'g')) END;

-- IDs: uppercase, no spaces. ' clm-000123 ' -> 'CLM-000123'
CREATE OR REPLACE MACRO clean_key(s) AS upper(replace(clean_text(s), ' ', ''));

-- Matching form for free-text labels. 'PIONEER CARE P.P.O.' -> 'pioneercareppo'
CREATE OR REPLACE MACRO lookup_key(s) AS regexp_replace(lower(s), '[^a-z0-9]', '', 'g');

-- The exports mix three date formats. Try each explicitly; anything else (e.g. '2025-13-45') -> NULL.
CREATE OR REPLACE MACRO parse_date(s) AS
    coalesce(
        try_strptime(clean_text(s), '%Y-%m-%d'),
        try_strptime(clean_text(s), '%m/%d/%Y'),
        try_strptime(clean_text(s), '%d-%b-%Y')
    )::DATE;

-- '$1,234.50' -> 1234.50, '(12.50)' -> -12.50, junk -> NULL
CREATE OR REPLACE MACRO parse_money(s) AS
    CASE WHEN clean_text(s) LIKE '(%)' THEN -1 ELSE 1 END
    * try_cast(regexp_replace(clean_text(s), '[^0-9.]', '', 'g') AS DECIMAL(12, 2));
