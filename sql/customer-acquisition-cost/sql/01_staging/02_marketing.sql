-- Meta Ads spend and where each user came from.
SET NOCOUNT ON;

DROP TABLE IF EXISTS staging.meta_ads, staging.users;

SELECT
    CAST(dbo.clean_text([date]) AS date)   AS spend_date,
    dbo.clean_text(campaign_name)          AS campaign_name,
    dbo.clean_text(adset_name)             AS adset_name,
    dbo.clean_text(placement)              AS placement,
    dbo.parse_money(spend)                 AS spend,          -- some rows export as '$1,234.50'
    TRY_CAST(impressions AS bigint)        AS impressions,
    TRY_CAST(clicks AS bigint)             AS clicks
INTO staging.meta_ads
FROM raw.meta_ads;

-- utm_source is free text from the landing-page URL ('fb', 'IG', 'instagram', blank, ...).
-- utm_map turns every known spelling into a channel; utm_campaign/utm_content map back to the
-- campaign and ad set names Ads Manager uses. Unknown values become 'Unmapped' so a check catches them.
WITH source_map AS (
    SELECT DISTINCT LOWER(dbo.clean_text(utm_source)) AS k, channel
    FROM raw.utm_map
    WHERE dbo.clean_text(utm_source) IS NOT NULL
)
SELECT
    u.user_id,
    dbo.parse_ts(u.signup_ts)                                                       AS signup_ts,
    COALESCE(m.channel, CASE WHEN dbo.clean_text(u.utm_source) IS NULL THEN 'Organic' ELSE 'Unmapped' END) AS channel,
    COALESCE(c.campaign_name, CASE WHEN m.channel = 'Meta Ads' THEN 'Unmapped' END) AS campaign_name,
    COALESCE(c.adset_name,    CASE WHEN m.channel = 'Meta Ads' THEN 'Unmapped' END) AS adset_name,
    dbo.clean_text(u.country)                                                       AS country
INTO staging.users
FROM raw.users AS u
LEFT JOIN source_map AS m ON m.k = LOWER(dbo.clean_text(u.utm_source))
LEFT JOIN raw.campaign_map AS c
    ON  c.utm_campaign = LOWER(dbo.clean_text(u.utm_campaign))   -- campaign tags are sometimes upper-cased
    AND c.utm_content  = LOWER(dbo.clean_text(u.utm_content));

INSERT INTO ops.clean_stats
SELECT 'meta_ads', (SELECT COUNT(*) FROM raw.meta_ads), 0, (SELECT COUNT(*) FROM staging.meta_ads), 'spend parsed from text'
UNION ALL
SELECT 'users', (SELECT COUNT(*) FROM raw.users), 0, (SELECT COUNT(*) FROM staging.users), 'utm tags mapped to channel, campaign, ad set';
GO
