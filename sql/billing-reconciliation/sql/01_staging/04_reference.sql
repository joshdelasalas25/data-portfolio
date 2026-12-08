-- Small, trusted reference tables: type them and move on.

CREATE OR REPLACE TABLE staging.fee_schedule AS
SELECT
    clean_key(payer_id)          AS payer_id,
    clean_key(cpt_code)          AS cpt_code,
    parse_money(allowed_amount)  AS allowed_amount,   -- contracted rate per unit
    parse_date(effective_from)   AS effective_from
FROM raw.fee_schedule;

CREATE OR REPLACE TABLE staging.payers AS
SELECT clean_key(payer_id) AS payer_id, clean_text(payer_name) AS payer_name, clean_text(payer_type) AS payer_type
FROM raw.payers;

CREATE OR REPLACE TABLE staging.providers AS
SELECT
    clean_key(provider_id)                   AS provider_id,
    -- master file has some names in caps; DuckDB has no initcap, so title-case word by word
    array_to_string(
        list_transform(string_split(lower(clean_text(provider_name)), ' '), lambda w: upper(w[1]) || w[2:]),
        ' '
    )                                        AS provider_name,
    clean_text(specialty)                    AS specialty,
    clean_key(state)                         AS state
FROM raw.providers;

INSERT INTO ops.clean_stats
SELECT t, n, 0, 0, n
FROM (VALUES ('fee_schedule', (SELECT count(*) FROM staging.fee_schedule)),
             ('payers',       (SELECT count(*) FROM staging.payers)),
             ('providers',    (SELECT count(*) FROM staging.providers))) AS v(t, n);
