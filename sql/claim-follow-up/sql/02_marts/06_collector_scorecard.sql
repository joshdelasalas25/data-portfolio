-- Collector scorecard: activity volume next to how fast each collector reaches guarantors and what they collect.
-- Only accounts that entered the queue at least 92 days before the export, so every account had time to pay.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.collector_scorecard;

WITH mature AS (
    SELECT a.* FROM build.fct_guarantor_accounts AS a CROSS JOIN ops.run_config AS cfg
    WHERE a.date_in <= DATEADD(day, -92, cfg.as_of_date)
),
per_agent AS (
    SELECT
        CASE WHEN GROUPING(agent_key) = 1 THEN 'team' ELSE agent_key END        AS agent_key,
        COUNT(*)                                                                AS accounts,
        SUM(activities)                                                         AS activities,
        SUM(calls)                                                              AS calls,
        SUM(CASE WHEN first_live_contact_date IS NOT NULL THEN 1 ELSE 0 END)    AS accounts_reached,
        AVG(1.0 * days_to_live_contact)                                         AS avg_days_to_live_contact,
        SUM(original_balance)                                                   AS placed,
        SUM(collected)                                                          AS collected
    FROM mature
    GROUP BY GROUPING SETS ((agent_key), ())
)
SELECT
    p.agent_key,
    COALESCE(d.user_name, 'Whole team')                 AS agent_name,
    p.accounts, p.activities, p.calls,
    1.0 * p.activities / NULLIF(p.accounts, 0)          AS activities_per_account,
    1.0 * p.accounts_reached / NULLIF(p.accounts, 0)    AS reach_rate,
    p.avg_days_to_live_contact,
    p.placed, p.collected,
    p.collected / NULLIF(p.placed, 0)                   AS collection_rate,
    p.collected / NULLIF(p.activities, 0)               AS collected_per_activity
INTO build.collector_scorecard
FROM per_agent AS p
LEFT JOIN build.dim_user AS d ON d.user_key = p.agent_key;
GO
