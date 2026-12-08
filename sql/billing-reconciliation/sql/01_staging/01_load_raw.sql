-- Land each extract as-is, every column as text. Typing happens in staging, where bad values
-- can be caught and logged instead of failing the load.

CREATE OR REPLACE TABLE raw.claims      AS SELECT * FROM read_csv('data/claims_export.csv',     all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.remittances AS SELECT * FROM read_csv('data/remittance_export.csv', all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.fee_schedule AS SELECT * FROM read_csv('data/fee_schedule.csv',    all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.payers      AS SELECT * FROM read_csv('data/payers.csv',            all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.providers   AS SELECT * FROM read_csv('data/providers.csv',         all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.payer_aliases AS SELECT * FROM read_csv('data/payer_aliases.csv',   all_varchar = true, header = true);

-- Rejected rows from every table, with the rule that removed them.
CREATE OR REPLACE TABLE ops.rejects (
    table_name    VARCHAR,
    record_key    VARCHAR,
    reject_reason VARCHAR,
    raw_record    VARCHAR   -- the original row as JSON, so nothing is lost
);

-- Row counts in and out of every staging table. Feeds the reject-rate check.
CREATE OR REPLACE TABLE ops.clean_stats (
    table_name         VARCHAR,
    rows_in            BIGINT,
    duplicates_removed BIGINT,
    rows_rejected      BIGINT,
    rows_out           BIGINT
);
