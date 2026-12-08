-- Land every file as text; typing happens in staging.

CREATE OR REPLACE TABLE raw.meta_ads      AS SELECT * FROM read_csv('data/meta_ads_daily.csv', all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.users         AS SELECT * FROM read_csv('data/users.csv',          all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.events        AS SELECT * FROM read_csv('data/events.csv',         all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.subscriptions AS SELECT * FROM read_csv('data/subscriptions.csv',  all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.payments      AS SELECT * FROM read_csv('data/payments.csv',       all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.ai_usage      AS SELECT * FROM read_csv('data/ai_usage_daily.csv', all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.utm_map       AS SELECT * FROM read_csv('data/utm_map.csv',        all_varchar = true, header = true);
CREATE OR REPLACE TABLE raw.campaign_map  AS SELECT * FROM read_csv('data/campaign_map.csv',   all_varchar = true, header = true);

CREATE OR REPLACE TABLE ops.clean_stats (table_name VARCHAR, rows_in BIGINT, rows_removed BIGINT, rows_out BIGINT, note VARCHAR);
