-- Land each export as-is, every column as text. Typing happens in staging, where bad values
-- are caught and logged instead of failing the load. Column names follow the source system.
SET NOCOUNT ON;

DROP TABLE IF EXISTS raw.waterfall_summary, raw.charge_denials, raw.eom_ar_summary, raw.payers, raw.providers,
    raw.service_centers, raw.procedures, raw.fee_schedule, raw.gl_accounts;

-- Transaction ledger: one row per charge, payment or adjustment, with the charge balance at export time.
CREATE TABLE raw.waterfall_summary (
    [Practice Code] nvarchar(400), [Acct Nbr] nvarchar(400), [Pat Person Nbr] nvarchar(400),
    [Charge SID] nvarchar(400), [PaymentSID] nvarchar(400), [Chg Activity Cnt] nvarchar(400),
    [Record Type Desc] nvarchar(400), [Date Svc From] nvarchar(400), [Date Post] nvarchar(400),
    [Procedure Code] nvarchar(400), [Units] nvarchar(400), [Credited Prov Name] nvarchar(400),
    [Svc Cntr Code] nvarchar(400), [Credited Carrier Code] nvarchar(400), [Credited Plan Code] nvarchar(400),
    [Resp Party Type] nvarchar(400), [Amount Charge] nvarchar(400), [Total Receipts] nvarchar(400),
    [Amount Adjust] nvarchar(400), [GL Acct Tag] nvarchar(400), [Amt Approved] nvarchar(400),
    [Pat Resp Amt] nvarchar(400), [Balance1] nvarchar(400)
);
CREATE TABLE raw.charge_denials (
    [Charge SID (Chg Lvl)] nvarchar(400), [Claim Number] nvarchar(400), [Practice Code] nvarchar(400),
    [Carrier Code] nvarchar(400), [Plan Code] nvarchar(400), [Procedure Code] nvarchar(400),
    [Svc Cntr Code] nvarchar(400), [Proc Event Date Svc From] nvarchar(400), [Chg Date Post] nvarchar(400),
    [Adjustment Reason Cd (Chg Lvl)] nvarchar(400), [ANSI Denial Cd (Chg Lvl) Desc] nvarchar(400),
    [Denial Group Desc (Chg Lvl)] nvarchar(400), [Chg Amt] nvarchar(400)
);
-- The system's own month-end aging report. Used only to prove our A/R ties out to it.
CREATE TABLE raw.eom_ar_summary (
    [Practice Code] nvarchar(400), [Charge SID] nvarchar(400), [Date Svc From] nvarchar(400),
    [Ins Resp (0-30)] nvarchar(400), [Ins Resp (31-60)] nvarchar(400), [Ins Resp (61-90)] nvarchar(400),
    [Ins Resp (91-120)] nvarchar(400), [Ins Resp (Over 120)] nvarchar(400),
    [Guar Resp (0-30)] nvarchar(400), [Guar Resp (31-60)] nvarchar(400), [Guar Resp (61-90)] nvarchar(400),
    [Guar Resp (91-120)] nvarchar(400), [Guar Resp (Over 120)] nvarchar(400),
    [Overpaid & Total UC] nvarchar(400), [Month End] nvarchar(400)
);
CREATE TABLE raw.payers (
    [Carrier Code] nvarchar(400), [Carrier Name] nvarchar(400), [Plan Code] nvarchar(400), [Plan Name] nvarchar(400),
    [Financial Class] nvarchar(400), [Timely Filing Days] nvarchar(400)
);
CREATE TABLE raw.providers (
    [Practice Code] nvarchar(400), [Credited Prov Name] nvarchar(400), [Specialty] nvarchar(400)
);
CREATE TABLE raw.service_centers (
    [Svc Cntr Code] nvarchar(400), [Svc Cntr Name] nvarchar(400), [Svc Cntr Class] nvarchar(400),
    [Practice Code] nvarchar(400), [Practice Name] nvarchar(400)
);
CREATE TABLE raw.procedures (
    [Procedure Code] nvarchar(400), [Procedure Desc] nvarchar(400), [Procedure Class Desc] nvarchar(400),
    [Charge Per Unit] nvarchar(400)
);
CREATE TABLE raw.fee_schedule (
    [Plan Code] nvarchar(400), [Procedure Code] nvarchar(400), [Contract Allowed Per Unit] nvarchar(400),
    [Effective From] nvarchar(400)
);
CREATE TABLE raw.gl_accounts (
    [GL Acct Tag] nvarchar(400), [GL Acct Tag Desc] nvarchar(400), [Adjustment Category] nvarchar(400),
    [Resp Party Type] nvarchar(400)
);

-- FORMAT = 'CSV' handles quoted fields such as "Dana Whitfield, MD"; empty fields load as NULL.
BULK INSERT raw.waterfall_summary FROM '$(data_dir)/waterfall_summary.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.charge_denials    FROM '$(data_dir)/charge_denials.csv'    WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.eom_ar_summary    FROM '$(data_dir)/eom_ar_summary.csv'    WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.payers            FROM '$(data_dir)/payers.csv'            WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.providers         FROM '$(data_dir)/providers.csv'         WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.service_centers   FROM '$(data_dir)/service_centers.csv'   WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.procedures        FROM '$(data_dir)/procedures.csv'        WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.fee_schedule      FROM '$(data_dir)/fee_schedule.csv'      WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.gl_accounts       FROM '$(data_dir)/gl_accounts.csv'       WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');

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
