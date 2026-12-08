-- Reusable cleaning functions.

CREATE OR REPLACE MACRO clean_text(s) AS
    CASE WHEN trim(s) IN ('', 'NULL', 'null', 'N/A') THEN NULL ELSE trim(s) END;

-- ' a05' -> 'A05'
CREATE OR REPLACE MACRO clean_id(s) AS upper(clean_text(s));

-- The dialer exports US-style timestamps; the phone system and CRM export ISO.
CREATE OR REPLACE MACRO parse_dialer_ts(s) AS try_strptime(clean_text(s), '%m/%d/%Y %H:%M:%S');
CREATE OR REPLACE MACRO parse_ts(s)        AS try_strptime(clean_text(s), '%Y-%m-%d %H:%M:%S');

-- QA scores are typed by hand: '85' and '85%' are the same score.
CREATE OR REPLACE MACRO parse_score(s) AS try_cast(replace(clean_text(s), '%', '') AS INTEGER);
