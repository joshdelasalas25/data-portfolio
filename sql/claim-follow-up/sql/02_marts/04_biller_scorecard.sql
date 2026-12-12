-- Biller scorecard for the period: how much each person did, what they worked on, and the cash it brought in.
-- The old dashboard ranked on notes count. This ranks on both, side by side.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.biller_scorecard, build.biller_weekly;

WITH period AS (
    SELECT a.*
    FROM build.fct_claim_activity AS a CROSS JOIN ops.run_config AS cfg
    WHERE a.act_date >= cfg.period_start AND a.act_date <= cfg.as_of_date
),
per_user AS (
    SELECT
        CASE WHEN GROUPING(user_key) = 1 THEN 'team' ELSE user_key END        AS user_key,
        COUNT(DISTINCT CONCAT(user_key, '|', act_date))                       AS active_days,   -- person-days
        COUNT(*)                                                              AS actions,
        SUM(1 - is_fix)                                                       AS notes,
        SUM(is_fix)                                                           AS rebills_appeals,
        COUNT(DISTINCT claim_no)                                              AS claims_worked,
        AVG(balance_at_work)                                                  AS avg_balance_worked,
        AVG(1.0 * days_since_dos)                                             AS avg_claim_age_worked,
        AVG(CASE WHEN days_since_dos > 60 THEN 1.0 ELSE 0 END)                AS share_on_over_60,
        SUM(credited_receipts)                                                AS collected_after_fix
    FROM period
    GROUP BY GROUPING SETS ((user_key), ())
)
SELECT
    u.user_key,
    COALESCE(d.user_name, 'Whole team')                                       AS user_name,
    u.active_days, u.actions, u.notes, u.rebills_appeals, u.claims_worked,
    1.0 * u.actions / NULLIF(u.active_days, 0)                                AS actions_per_day,
    1.0 * u.rebills_appeals / NULLIF(u.actions, 0)                            AS fix_share,
    u.avg_balance_worked, u.avg_claim_age_worked, u.share_on_over_60,
    u.collected_after_fix,
    u.collected_after_fix / NULLIF(u.active_days, 0)                          AS collected_per_day,
    -- the two leaderboards: by volume (what the old dashboard showed) and by cash
    CASE WHEN u.user_key <> 'team'
         THEN RANK() OVER (PARTITION BY CASE WHEN u.user_key = 'team' THEN 1 ELSE 0 END ORDER BY u.actions DESC) END AS rank_by_actions,
    CASE WHEN u.user_key <> 'team'
         THEN RANK() OVER (PARTITION BY CASE WHEN u.user_key = 'team' THEN 1 ELSE 0 END
                           ORDER BY u.collected_after_fix / NULLIF(u.active_days, 0) DESC) END                AS rank_by_cash
INTO build.biller_scorecard
FROM per_user AS u
LEFT JOIN build.dim_user AS d ON d.user_key = u.user_key;

-- Weekly trend per biller, for the coaching view.
SELECT a.user_key, dd.week_start,
       COUNT(*) AS actions, SUM(1 - a.is_fix) AS notes, SUM(a.is_fix) AS rebills_appeals,
       SUM(a.credited_receipts) AS collected_after_fix
INTO build.biller_weekly
FROM build.fct_claim_activity AS a
JOIN build.dim_date AS dd ON dd.date_key = a.act_date
GROUP BY a.user_key, dd.week_start;
GO
