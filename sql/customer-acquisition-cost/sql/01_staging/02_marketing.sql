-- Meta Ads spend and where each user came from.

CREATE OR REPLACE TABLE staging.meta_ads AS
SELECT
    clean_text(date)::DATE           AS spend_date,
    clean_text(campaign_name)        AS campaign_name,
    clean_text(adset_name)           AS adset_name,
    clean_text(placement)            AS placement,
    parse_money(spend)               AS spend,          -- some rows export as '$1,234.50'
    try_cast(impressions AS BIGINT)  AS impressions,
    try_cast(clicks AS BIGINT)       AS clicks
FROM raw.meta_ads;

-- utm_source is free text from the landing-page URL ('fb', 'IG', 'instagram', blank, ...).
-- utm_map turns every known spelling into a channel; utm_campaign/utm_content map back to the
-- campaign and ad set names Ads Manager uses. Unknown values become 'Unmapped' so a check catches them.
CREATE OR REPLACE TABLE staging.users AS
SELECT
    u.user_id,
    parse_ts(u.signup_ts)                                                    AS signup_ts,
    coalesce(m.channel, CASE WHEN clean_text(u.utm_source) IS NULL THEN 'Organic' ELSE 'Unmapped' END) AS channel,
    coalesce(c.campaign_name, CASE WHEN m.channel = 'Meta Ads' THEN 'Unmapped' END) AS campaign_name,
    coalesce(c.adset_name,    CASE WHEN m.channel = 'Meta Ads' THEN 'Unmapped' END) AS adset_name,
    clean_text(u.country)                                                    AS country
FROM raw.users AS u
LEFT JOIN (
    SELECT DISTINCT lower(clean_text(utm_source)) AS k, channel FROM raw.utm_map WHERE clean_text(utm_source) IS NOT NULL
) AS m ON m.k = lower(clean_text(u.utm_source))
LEFT JOIN raw.campaign_map AS c
    ON  c.utm_campaign = lower(clean_text(u.utm_campaign))   -- campaign tags are sometimes upper-cased
    AND c.utm_content  = lower(clean_text(u.utm_content));

INSERT INTO ops.clean_stats
SELECT 'meta_ads', (SELECT count(*) FROM raw.meta_ads), 0, (SELECT count(*) FROM staging.meta_ads), 'spend parsed from text'
UNION ALL
SELECT 'users', (SELECT count(*) FROM raw.users), 0, (SELECT count(*) FROM staging.users), 'utm tags mapped to channel, campaign, ad set';
