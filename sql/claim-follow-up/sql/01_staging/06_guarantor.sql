-- Patient balances: the collections queue, the collectors' activity log and patient payments.
SET NOCOUNT ON;

DROP TABLE IF EXISTS #acct_typed, #acct_checked, #gact_typed, #gact_checked, #gpay_typed, #gpay_checked;

---------------------------------------------------------------- accounts in the collections queue
WITH deduped AS (SELECT DISTINCT * FROM raw.guarantor_collections)
SELECT
    TRY_CAST(dbo.clean_text(d.[Account #]) AS bigint)  AS account_no,
    dbo.clean_text(d.[Guarantor Name])                 AS guarantor_name,
    dbo.clean_text(d.[Practice Name])                  AS practice_name,
    dbo.clean_text(d.[Activity Type])                  AS next_activity_type,
    CAST(dbo.lookup_key(d.[Agent Responsible]) AS nvarchar(100)) AS agent_key,
    dbo.clean_text(d.[Agent Responsible])              AS agent_name_raw,
    dbo.parse_date(d.[Date In])                        AS date_in,
    dbo.parse_money(d.[Original Balance])              AS original_balance,
    dbo.parse_money(d.[Amt Col Charges])               AS balance,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #acct_typed
FROM deduped AS d;

SELECT t.*,
    CAST(CASE
        WHEN t.account_no IS NULL                                THEN 'missing Account #'
        WHEN t.date_in IS NULL                                   THEN 'unparseable Date In'
        WHEN t.original_balance IS NULL OR t.balance IS NULL     THEN 'unparseable amount'
        WHEN t.agent_key IS NULL OR t.agent_key = ''             THEN 'missing Agent Responsible'
    END AS varchar(100)) AS reject_reason
INTO #acct_checked
FROM #acct_typed AS t;

WITH k AS (SELECT reject_reason, COUNT(*) OVER (PARTITION BY account_no) AS n FROM #acct_checked WHERE reject_reason IS NULL)
UPDATE k SET reject_reason = 'Account # exported twice with different values' WHERE n > 1;

DROP TABLE IF EXISTS staging.guarantor_accounts;
SELECT account_no, guarantor_name, practice_name, next_activity_type, agent_key, agent_name_raw, date_in,
       original_balance, balance
INTO staging.guarantor_accounts
FROM #acct_checked WHERE reject_reason IS NULL;
CREATE UNIQUE CLUSTERED INDEX ix_accounts ON staging.guarantor_accounts (account_no);

INSERT INTO ops.rejects
SELECT 'guarantor_accounts', CAST(account_no AS nvarchar(400)), reject_reason, raw_record
FROM #acct_checked WHERE reject_reason IS NOT NULL;
INSERT INTO ops.clean_stats
SELECT 'guarantor_accounts', (SELECT COUNT(*) FROM raw.guarantor_collections),
       (SELECT COUNT(*) FROM raw.guarantor_collections) - (SELECT COUNT(*) FROM #acct_typed),
       (SELECT COUNT(*) FROM #acct_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.guarantor_accounts);
GO

---------------------------------------------------------------- collector activity
WITH deduped AS (SELECT DISTINCT * FROM raw.guarantor_activity)
SELECT
    TRY_CAST(dbo.clean_text(d.[SID]) AS bigint)        AS activity_sid,
    TRY_CAST(dbo.clean_text(d.[Account #]) AS bigint)  AS account_no,
    dbo.clean_text(d.[Activity Type])                  AS activity_type,
    CAST(dbo.lookup_key(d.[User Created Name]) AS nvarchar(100)) AS user_key,
    dbo.clean_text(d.[User Created Name])              AS user_name_raw,
    dbo.parse_date(d.[Date Executed])                  AS date_executed,
    dbo.parse_date(d.[Date Scheduled])                 AS date_scheduled,
    dbo.clean_text(d.[Resolution])                     AS resolution,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #gact_typed
FROM deduped AS d;

SELECT t.*,
    CAST(CASE
        WHEN t.activity_sid IS NULL     THEN 'missing SID'
        WHEN t.date_executed IS NULL    THEN 'unparseable Date Executed'
        WHEN a.account_no IS NULL       THEN 'account not in collections queue'
    END AS varchar(100)) AS reject_reason
INTO #gact_checked
FROM #gact_typed AS t
LEFT JOIN staging.guarantor_accounts AS a ON a.account_no = t.account_no;

WITH k AS (SELECT reject_reason, COUNT(*) OVER (PARTITION BY activity_sid) AS n FROM #gact_checked WHERE reject_reason IS NULL)
UPDATE k SET reject_reason = 'SID exported twice with different values' WHERE n > 1;

DROP TABLE IF EXISTS staging.guarantor_activity;
SELECT activity_sid, account_no, activity_type, user_key, user_name_raw, date_executed, date_scheduled, resolution
INTO staging.guarantor_activity
FROM #gact_checked WHERE reject_reason IS NULL;
CREATE UNIQUE CLUSTERED INDEX ix_gact ON staging.guarantor_activity (activity_sid);

INSERT INTO ops.rejects
SELECT 'guarantor_activity', CAST(activity_sid AS nvarchar(400)), reject_reason, raw_record
FROM #gact_checked WHERE reject_reason IS NOT NULL;
INSERT INTO ops.clean_stats
SELECT 'guarantor_activity', (SELECT COUNT(*) FROM raw.guarantor_activity),
       (SELECT COUNT(*) FROM raw.guarantor_activity) - (SELECT COUNT(*) FROM #gact_typed),
       (SELECT COUNT(*) FROM #gact_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.guarantor_activity);
GO

---------------------------------------------------------------- patient payments
WITH deduped AS (SELECT DISTINCT * FROM raw.guarantor_payments)
SELECT
    TRY_CAST(dbo.clean_text(d.[PaymentSID]) AS bigint) AS payment_sid,
    TRY_CAST(dbo.clean_text(d.[Account #]) AS bigint)  AS account_no,
    dbo.parse_date(d.[Date Post])                      AS post_date,
    dbo.parse_money(d.[Total Receipts])                AS receipts,
    REPLACE((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES), '\/', '/') AS raw_record
INTO #gpay_typed
FROM deduped AS d;

SELECT t.*,
    CAST(CASE
        WHEN t.payment_sid IS NULL      THEN 'missing PaymentSID'
        WHEN t.post_date IS NULL        THEN 'unparseable Date Post'
        WHEN t.receipts IS NULL         THEN 'unparseable amount'
        WHEN a.account_no IS NULL       THEN 'account not in collections queue'
    END AS varchar(100)) AS reject_reason
INTO #gpay_checked
FROM #gpay_typed AS t
LEFT JOIN staging.guarantor_accounts AS a ON a.account_no = t.account_no;

DROP TABLE IF EXISTS staging.guarantor_payments;
SELECT payment_sid, account_no, post_date, receipts
INTO staging.guarantor_payments
FROM #gpay_checked WHERE reject_reason IS NULL;
CREATE UNIQUE CLUSTERED INDEX ix_gpay ON staging.guarantor_payments (payment_sid);

INSERT INTO ops.rejects
SELECT 'guarantor_payments', CAST(payment_sid AS nvarchar(400)), reject_reason, raw_record
FROM #gpay_checked WHERE reject_reason IS NOT NULL;
INSERT INTO ops.clean_stats
SELECT 'guarantor_payments', (SELECT COUNT(*) FROM raw.guarantor_payments),
       (SELECT COUNT(*) FROM raw.guarantor_payments) - (SELECT COUNT(*) FROM #gpay_typed),
       (SELECT COUNT(*) FROM #gpay_checked WHERE reject_reason IS NOT NULL),
       (SELECT COUNT(*) FROM staging.guarantor_payments);
GO
