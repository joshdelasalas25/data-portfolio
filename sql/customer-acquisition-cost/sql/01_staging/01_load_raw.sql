-- Land every file as text; typing happens in staging. $(data_dir) is passed in by run.sh.
SET NOCOUNT ON;

DROP TABLE IF EXISTS raw.meta_ads, raw.users, raw.events, raw.subscriptions, raw.payments, raw.ai_usage,
                     raw.utm_map, raw.campaign_map;

CREATE TABLE raw.meta_ads (
    [date] nvarchar(400), campaign_name nvarchar(400), adset_name nvarchar(400), placement nvarchar(400),
    spend nvarchar(400), impressions nvarchar(400), clicks nvarchar(400)
);
CREATE TABLE raw.users (
    user_id nvarchar(400), signup_ts nvarchar(400), utm_source nvarchar(400), utm_medium nvarchar(400),
    utm_campaign nvarchar(400), utm_content nvarchar(400), country nvarchar(400)
);
CREATE TABLE raw.events        (event_id nvarchar(400), user_id nvarchar(400), event_name nvarchar(400), event_ts nvarchar(400));
CREATE TABLE raw.subscriptions (
    subscription_id nvarchar(400), user_id nvarchar(400), [plan] nvarchar(400), monthly_price nvarchar(400),
    started_at nvarchar(400), canceled_at nvarchar(400)
);
CREATE TABLE raw.payments      (payment_id nvarchar(400), user_id nvarchar(400), charged_at nvarchar(400), amount_usd nvarchar(400), status nvarchar(400));
CREATE TABLE raw.ai_usage (
    user_id nvarchar(400), usage_date nvarchar(400), provider nvarchar(400), model nvarchar(400),
    generations nvarchar(400), output_units nvarchar(400), cost_usd nvarchar(400)
);
CREATE TABLE raw.utm_map       (utm_source nvarchar(400), channel nvarchar(400));
CREATE TABLE raw.campaign_map  (utm_campaign nvarchar(400), campaign_name nvarchar(400), utm_content nvarchar(400), adset_name nvarchar(400));

BULK INSERT raw.meta_ads      FROM '$(data_dir)/meta_ads_daily.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.users         FROM '$(data_dir)/users.csv'          WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.events        FROM '$(data_dir)/events.csv'         WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.subscriptions FROM '$(data_dir)/subscriptions.csv'  WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.payments      FROM '$(data_dir)/payments.csv'       WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.ai_usage      FROM '$(data_dir)/ai_usage_daily.csv' WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a', TABLOCK);
BULK INSERT raw.utm_map       FROM '$(data_dir)/utm_map.csv'        WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');
BULK INSERT raw.campaign_map  FROM '$(data_dir)/campaign_map.csv'   WITH (FORMAT = 'CSV', FIRSTROW = 2, ROWTERMINATOR = '0x0a');

DROP TABLE IF EXISTS ops.clean_stats;
CREATE TABLE ops.clean_stats (table_name varchar(50), rows_in int, rows_removed int, rows_out int, note varchar(200));
GO
