-- Land each export as-is, every column as text. Typing happens in staging, where bad values
-- are caught and logged instead of failing the load. Column names follow the source system.
SET NOCOUNT ON;

DROP TABLE IF EXISTS raw.claim_control_worksheet, raw.claim_user_activity, raw.claim_payments,
    raw.guarantor_collections, raw.guarantor_activity, raw.guarantor_payments,
    raw.payers, raw.furc_codes, raw.service_centers;

-- The claim follow-up work queue: every claim added to Claim Control, with its balance and snooze date at export.
CREATE TABLE raw.claim_control_worksheet (
    [Claim #] nvarchar(400), [FURC Code] nvarchar(400), [Claim FURC] nvarchar(400),
    [Carrier Code] nvarchar(400), [Carrier Name] nvarchar(400), [Plan Code] nvarchar(400), [Plan Name] nvarchar(400),
    [Practice Name] nvarchar(400), [Svc Cntr Code] nvarchar(400), [Pat #] nvarchar(400),
    [Service Date] nvarchar(400), [Bill Date] nvarchar(400), [Amount Billed] nvarchar(400),
    [Amount Balance] nvarchar(400), [Date Added to Claim Control] nvarchar(400), [Snooze Date] nvarchar(400),
    [Denied?] nvarchar(400), [Rejections] nvarchar(400), [Tracking Number] nvarchar(400)
);
-- Claim User Productivity: one row per note, rebill or appeal a biller logged on a claim.
CREATE TABLE raw.claim_user_activity (
    [Act Date] nvarchar(400), [Claim Date Worked] nvarchar(400), [User Name] nvarchar(400), [Claim #] nvarchar(400),
    [Type] nvarchar(400), [Notes] nvarchar(1000), [Claim FURC] nvarchar(400), [Practice Code] nvarchar(400),
    [Practice Name] nvarchar(400), [Svc Cntr Code] nvarchar(400), [Svc Cntr Name] nvarchar(400),
    [Carrier Code] nvarchar(400), [Carrier Name] nvarchar(400), [Plan Code] nvarchar(400), [Plan Name] nvarchar(400),
    [DOS] nvarchar(400), [Date Billed] nvarchar(400), [Claim Balance] nvarchar(400)
);
-- Payments and adjustments posted to claims in the queue.
CREATE TABLE raw.claim_payments (
    [PaymentSID] nvarchar(400), [Claim #] nvarchar(400), [Carrier Code] nvarchar(400), [Date Post] nvarchar(400),
    [Total Receipts] nvarchar(400), [Amount Adjust] nvarchar(400), [GL Acct Tag] nvarchar(400)
);
-- Guarantor Collections: patient balances in the collections queue.
CREATE TABLE raw.guarantor_collections (
    [Account #] nvarchar(400), [Guarantor Name] nvarchar(400), [Practice Name] nvarchar(400),
    [Activity Type] nvarchar(400), [Agent Responsible] nvarchar(400), [Date In] nvarchar(400),
    [Original Balance] nvarchar(400), [Amt Col Charges] nvarchar(400)
);
-- Guarantor Productivity: one row per statement, call or plan a collector logged.
CREATE TABLE raw.guarantor_activity (
    [SID] nvarchar(400), [Account #] nvarchar(400), [Practice Name] nvarchar(400), [Activity Type] nvarchar(400),
    [Create User Col Activity] nvarchar(400), [User Created Name] nvarchar(400), [Date Executed] nvarchar(400),
    [Date Scheduled] nvarchar(400), [Note] nvarchar(1000), [Resolution] nvarchar(400), [Resp Party Type] nvarchar(400)
);
CREATE TABLE raw.guarantor_payments (
    [PaymentSID] nvarchar(400), [Account #] nvarchar(400), [Date Post] nvarchar(400), [Total Receipts] nvarchar(400)
);
CREATE TABLE raw.payers (
    [Carrier Code] nvarchar(400), [Carrier Name] nvarchar(400), [Plan Code] nvarchar(400), [Plan Name] nvarchar(400),
    [Financial Class] nvarchar(400), [Timely Filing Days] nvarchar(400)
);
CREATE TABLE raw.furc_codes (
    [FURC Code] nvarchar(400), [FURC Desc] nvarchar(400), [FURC Group] nvarchar(400), [Fixing Action] nvarchar(400)
);
CREATE TABLE raw.service_centers (
    [Svc Cntr Code] nvarchar(400), [Svc Cntr Name] nvarchar(400), [Practice Code] nvarchar(400),
    [Practice Name] nvarchar(400)
);

-- FORMAT = 'CSV' handles quoted fields such as notes with commas; empty fields load as NULL.
BULK INSERT raw.claim_control_worksheet FROM '$(data_dir)/claim_control_worksheet.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.claim_user_activity     FROM '$(data_dir)/claim_user_activity.csv'     WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.claim_payments          FROM '$(data_dir)/claim_payments.csv'          WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.guarantor_collections   FROM '$(data_dir)/guarantor_collections.csv'   WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.guarantor_activity      FROM '$(data_dir)/guarantor_activity.csv'      WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.guarantor_payments      FROM '$(data_dir)/guarantor_payments.csv'      WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.payers                  FROM '$(data_dir)/payers.csv'                  WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.furc_codes              FROM '$(data_dir)/furc_codes.csv'              WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.service_centers         FROM '$(data_dir)/service_centers.csv'         WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');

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
