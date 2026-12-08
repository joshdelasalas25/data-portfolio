-- Reusable cleaning functions.

CREATE OR REPLACE MACRO clean_text(s) AS
    CASE WHEN trim(s) IN ('', 'NULL', 'null', 'N/A', '(none)') THEN NULL ELSE trim(s) END;

-- '$1,234.50' -> 1234.50
CREATE OR REPLACE MACRO parse_money(s) AS try_cast(regexp_replace(clean_text(s), '[^0-9.\-]', '', 'g') AS DECIMAL(12, 2));

-- ISO-8601 with a trailing Z, as the product and billing systems export it
CREATE OR REPLACE MACRO parse_ts(s) AS try_strptime(clean_text(s), '%Y-%m-%dT%H:%M:%SZ');
