-- Land each extract as-is, every column as text. Typing happens in staging, where bad values
-- can be caught and logged instead of failing the load. $(data_dir) is passed in by run.sh.
SET NOCOUNT ON;

DROP TABLE IF EXISTS raw.claims, raw.remittances, raw.fee_schedule, raw.payers, raw.providers, raw.payer_aliases;

CREATE TABLE raw.claims (
    claim_id nvarchar(400), provider_id nvarchar(400), payer_name nvarchar(400), patient_ref nvarchar(400),
    service_date nvarchar(400), submitted_date nvarchar(400), cpt_code nvarchar(400), units nvarchar(400),
    billed_amount nvarchar(400)
);
CREATE TABLE raw.remittances (
    remit_id nvarchar(400), claim_ref nvarchar(400), payer_id nvarchar(400), paid_date nvarchar(400),
    paid_amount nvarchar(400), patient_resp_amount nvarchar(400), contractual_adj_amount nvarchar(400),
    adj_reason_code nvarchar(400)
);
CREATE TABLE raw.fee_schedule  (payer_id nvarchar(400), cpt_code nvarchar(400), allowed_amount nvarchar(400), effective_from nvarchar(400));
CREATE TABLE raw.payers        (payer_id nvarchar(400), payer_name nvarchar(400), payer_type nvarchar(400));
CREATE TABLE raw.providers     (provider_id nvarchar(400), provider_name nvarchar(400), specialty nvarchar(400), state nvarchar(400));
CREATE TABLE raw.payer_aliases (alias nvarchar(400), payer_id nvarchar(400));

-- FORMAT = 'CSV' handles quoted fields; empty fields load as NULL.
BULK INSERT raw.claims        FROM '$(data_dir)/claims_export.csv'     WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.remittances   FROM '$(data_dir)/remittance_export.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.fee_schedule  FROM '$(data_dir)/fee_schedule.csv'      WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.payers        FROM '$(data_dir)/payers.csv'            WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.providers     FROM '$(data_dir)/providers.csv'         WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.payer_aliases FROM '$(data_dir)/payer_aliases.csv'     WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');

-- Rejected rows from every table, with the rule that removed them.
DROP TABLE IF EXISTS ops.rejects;
CREATE TABLE ops.rejects (
    table_name    varchar(50),
    record_key    nvarchar(400),
    reject_reason varchar(100),
    raw_record    nvarchar(max)   -- the original row as JSON, so nothing is lost
);

-- Row counts in and out of every staging table. Feeds the reject-rate check.
DROP TABLE IF EXISTS ops.clean_stats;
CREATE TABLE ops.clean_stats (
    table_name         varchar(50),
    rows_in            int,
    duplicates_removed int,
    rows_rejected      int,
    rows_out           int
);
GO
